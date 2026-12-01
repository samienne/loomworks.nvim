# clangd LSP integration

How the clangd integration implements the core LSP integration contract
(`spec/plugin.md` §9). Lives at `lua/loomworks/integrations/lsp/clangd.lua`.
Section numbers in this file are local.

## 1. Server name

`server = "clangd"`. Modules emit `lsp_configs` entries with this server
name to route their projects through this integration.

## 2. Per-server entry fields

Beyond the core-defined `server` and `root_dir` fields ([loomworks core §8.4](https://github.com/samienne/loomworks/blob/main/spec/core/module-interface.md)
`lsp_configs`), this integration recognises:

| Field | Purpose |
|-------|---------|
| `binary` | Override server executable; `${ENV_VAR}` expansion supported |
| `binary_required` | When `true` and `binary` is missing, refuse to start and surface an error. Use when stock PATH `clangd` would be actively wrong (e.g., SDK clangd required for platform headers) |
| `compile_commands_dir` | Absolute directory containing `compile_commands.json` |

Modules typically populate `compile_commands_dir` from a ConfigUnit's
build directory. They may resolve cross-configuration references
internally (e.g., redirecting to another configuration's build dir for
a `compile_commands_from` setting) — by the time the entry reaches
this integration, all paths are fully resolved.

Per plugin.md §9.1, `compile_commands_dir` is set **only** when the unit
supplying the database is configured on this machine; otherwise the entry
carries `db_state = "unconfigured"` and no `compile_commands_dir`. The
integration additionally **ignores** any `compile_commands_dir` on an entry
whose `db_state` is `"unconfigured"` (defence against a module that sets
both), so clangd is never pointed at a database left in an unconfigured
unit's build directory — e.g. a months-old native `compile_commands.json`
from another toolchain.

The `compile_commands_dir` a module supplies may be a loomworks-generated
directory rather than the build directory. The cmake module **always**
points clangd at its own generated `compile_commands.json` directory (under
`.lw/cache/cc/`; `.nvim/cache/cc/` before lw 0.2.0), for every generator — Ninja and Makefiles included, not
only Visual Studio / Xcode — unless the configuration sets
`compile_commands_generated = false` (or redirects via
`compile_commands_from`), in which case clangd points at the build
directory's native database (see [loomworks `spec/modules/cmake.md`](https://github.com/samienne/loomworks/blob/main/spec/modules/cmake.md)
§12). clangd consumes the generated directory identically; for an MSVC
compiler the entries use `cl.exe` as the driver so clangd's cl-compatible
mode applies.

**Trust ([loomworks core §17](https://github.com/samienne/loomworks/blob/main/spec/core/trust.md)).** A `binary` a module forwards comes either from the signed
working copy (a module's program-bearing `type_config` key, [loomworks core §17.6](https://github.com/samienne/loomworks/blob/main/spec/core/trust.md)) or from
the active tool's **detected** data ([loomworks core §17.7](https://github.com/samienne/loomworks/blob/main/spec/core/trust.md)); a binary override in
`loomworks.json` never reaches this integration. The user options of §12
(`extra_args` included — e.g. `--query-driver` makes clangd execute compilers)
exist only in the signed working copy.

## 3. Per-buffer cmd resolution

The `cmd` function the integration installs into `vim.lsp.config`
resolves per buffer:

1. Look up the buffer's project in the workspace.
2. If the project matches a loomworks clangd entry:
   a. Override the base cmd with `entry.binary` when present.
   b. Append `--compile-commands-dir=<dir>` when `entry.db_state` is not
      `"unconfigured"` and the referenced `compile_commands.json` exists.
      In the default (gated) path a project buffer only reaches this step
      when both hold (§3.1); the condition matters for the `lsp = false`
      opt-out path, where the server starts regardless.
3. If `entry.binary_required` is `true` and the binary is missing:
   refuse to start, surface an error notification. **Do not fall back
   to the base `clangd`** — a wrong binary could index successfully
   against the wrong sysroot and produce subtly broken results.
4. If no project matches: fall through to the base cmd passed into
   `cmd_factory` (the user's config, or integration defaults).

This lets a single nvim session transparently use an SDK clangd for
buffers inside a workspace project and the user's stock clangd for
buffers outside any workspace.

### 3.1 Withholding (`withhold_reason`)

clangd needs a compilation database to produce meaningful results inside
a workspace project, so the integration implements plugin.md §9.3
`withhold_reason(entry)`:

| Entry | Result |
|-------|--------|
| `db_state == "unconfigured"` | `"unconfigured"` — the active unit (or the unit the database is redirected to) is not configured on this machine, or there is no active profile |
| `db_error` set (a non-empty string) | `"db_failed"` — the last regeneration of the owned database failed ([API.md](../../protocol/API.md) §13 `db_error`); the database on disk, if any, does not match the last configure |
| `db_fresh == false` | `"db_stale"` — the owned database is not yet regenerated from the unit's last configure: a regeneration is pending or running, or the configure output does not allow one yet |
| `db_state` ready but no `compile_commands_dir`, or no `compile_commands.json` in it | `"no_db"` — configured here, but no database exists (yet). In the default path the §9.7 hold already waits for generation, so this is reached only when generation is impossible or failed |
| otherwise | `nil` — start |

The rows are checked in this order. `db_fresh` and `db_error` are optional
(loomworks 0.2.5+): an entry without `db_fresh` — an older daemon, or a
module that cannot tell — counts as fresh, so it is decided by the database
on disk alone, as before.

`"db_stale"` and `"db_failed"` are **start-only** reasons (plugin.md §9.3,
`withhold_reason` returns `true` as its second value; `"unconfigured"` and
`"no_db"` are not):

- **No clangd running for the entry's `root_dir`** — the buffer is held with
  no fallback and no timeout: a clangd started on that database (or on the
  stock discovery) is exactly the wrong-flags state this rule prevents. It
  starts, with the entry's `--compile-commands-dir`, once the daemon reports
  the database fresh with no error.
- **A clangd already running for it** (typically: a reconfigure made the
  database stale) — it **keeps running**; it is not stopped, and a new buffer
  routed to the entry attaches to it. clangd reloads `compile_commands.json`
  itself when the daemon rewrites it, so when the entry turns fresh again the
  client is **not restarted** for having been stale; it is restarted only by
  the `on_active_set_changed` rule (§7): its recorded
  `--compile-commands-dir` differs from, or lacks, the directory the entry
  resolves, or its binary changed. While the entry is stale or failed no
  restart happens at all — not by `on_active_set_changed`, not by the
  owned-database nudge, not by `reconcile_on_attach` — since it would start
  clangd on a database that is not current; the comparison is made against
  the state the client was started with, once the entry is fresh.

In both cases the buffer's status is `withheld_db_stale` /
`withheld_db_failed` (plugin.md §9.8), also for a buffer attached to the
running client. The status page shows the reason: "clangd: compile_commands
regenerating" for `"db_stale"`, "clangd: compile_commands generation failed:
<first line of `db_error`>" for `"db_failed"` (the other reasons read
"clangd withheld — <reason>"); the statusline component shows `(db stale)` /
`(db failed)` (plugin.md UI §4).

A withheld buffer with no running client to join gets **no clangd client** (plugin.md §9.8): not a clangd
started without `--compile-commands-dir`. It starts automatically once the
database becomes available — the unit is configured, the owned database is
generated (completion signal, [loomworks core §8.4](https://github.com/samienne/loomworks/blob/main/spec/core/module-interface.md)), or the user switches to a profile
whose unit is configured here — and the workspace's clangd clients are
stopped when the user switches to a profile whose unit for their project is
not configured here. Buffers outside the workspace root are unaffected
(§3 step 4). A buffer under the workspace root that belongs to no project
uses the workspace entry (plugin.md §9.8 *Decision*): the database of the first
project, in key order, whose entry is usable; when no project's entry is
usable it is withheld too, so a stock clangd never discovers a stale
`compile_commands.json` under the root (such as `<root>/build/`) on its own.

With deferred start (plugin.md §9.7), in the default path this resolution runs only after the workspace is ready, so step 2 normally finds the project and the resolved directory on the first start. When the generated `compile_commands.json` first appears *after* the workspace became ready (a project's first-ever configure), the buffer was withheld (`"no_db"` or `"unconfigured"`, §3.1) rather than started without a database; the LSP layer (plugin.md §9.2) starts the client on the configure / generation-completion signal ([loomworks core §8.4](https://github.com/samienne/loomworks/blob/main/spec/core/module-interface.md), plugin.md §9.8, [loomworks cmake spec §12.4](https://github.com/samienne/loomworks/blob/main/spec/modules/cmake.md)) without the buffer being reopened.

## 4. Per-buffer root_dir resolution

Same shape as cmd:

1. If the buffer matches a project: use `entry.root_dir` — unless the
   entry is withheld (§3.1), in which case no root is reported and no
   client starts (plugin.md §9.8).
2. If the buffer is under the workspace root but in no project: use the
   workspace entry's `root_dir` (plugin.md §9.8 *Decision*), or report no root
   when it is withheld.
3. Otherwise: `vim.fs.root(bufnr, root_markers)` against the
   integration's defaults.

Excluded buffers (via core's `loomworks.lsp.excluded(bufnr)`) never
match — they get the fall-through path so the LspAttach detach hook
can later remove the client.

## 5. Default config

When the user calls `loomworks.setup({})` without an explicit `lsp`
opt-in, this integration's `default_enable = true` triggers
installation with the following defaults:

- `cmd = { "clangd" }` — wrapped by `cmd_factory`
- `root_markers = { ".clangd", ".clang-tidy", ".clang-format",
  "compile_commands.json", "compile_flags.txt", ".git" }`
- `filetypes = { "c", "cpp", "objc", "objcpp", "cuda", "proto" }`
- `capabilities` — auto-detected from completion plugins (see §6)

## 6. Capability auto-detection

When the user does not pass `capabilities` in their setup config,
`build_config` auto-merges completion plugin capabilities on top of
the default LSP protocol capabilities:

- `blink.cmp.get_lsp_capabilities()` if blink.cmp is loaded
- `cmp_nvim_lsp.default_capabilities()` if cmp_nvim_lsp is loaded
- otherwise: stock `vim.lsp.protocol.make_client_capabilities()`

The user's explicit `capabilities` always wins.

## 7. Lifecycle hooks

- `on_active_set_changed()` — restart clients whose resolved `binary`
  or `compile_commands_dir` changed for the new active set and whose
  entry is still usable. Starting clients for newly usable buffers and
  stopping clients whose entry became withheld (§3.1) is done by the LSP layer's
  re-evaluation (plugin.md §9.8) through the managed-stop path; the hook does
  not restart a client into a withheld state. For an entry withheld for a
  start-only reason (`"db_stale"`, `"db_failed"`, §3.1) the client keeps
  running and the hook neither restarts it nor records the entry's new
  state: the comparison is deferred until the entry is fresh, against the
  state the client was started with. `reconcile_on_attach` and
  `on_owned_database_changed` likewise never restart a client while its
  entry is withheld.
- **Deferred start (plugin.md §9.7)** normally holds clangd until the workspace is ready, so in the default path it starts already-correct and no startup restart occurs. `reconcile_on_attach(client)` remains as the repair path for the `lsp = false` opt-out (where loomworks cannot hold the start) and as a safety net: on attach, if a client's recorded cmd lacks the resolved `--compile-commands-dir`, it is restarted once. In the gated default path it finds the directory already applied and does nothing.

## 8. Status fields

`status_extras(entry)` reports per-server fields shown on the status
page:

| Field | Source |
|-------|--------|
| `binary` | Resolved from `entry.binary` or `"clangd"` |
| `binary_required` | `entry.binary_required` |
| `compile_commands_dir` | `entry.compile_commands_dir` (or `(not found)`; `(unconfigured)` when `db_state` is `"unconfigured"`) |
| `binary_resolved` | Whether the binary actually exists on disk |
| `withheld` | `withhold_reason(entry)` (§3.1) — `nil` when clangd may run; shown on the status page (`withheld_label`: "clangd withheld — …", or for a start-only reason "clangd: compile_commands …") so a missing client, or a client on a database that is not current, is explained |

## 9. Flag injection

`cmd_factory` appends three categories of flags to every clangd cmd,
regardless of whether the user passed their own `cmd` or relies on
the integration defaults:

### 9.1 Always-on (no user opt-out)

| Flag | Effect | Available since |
|------|--------|-----------------|
| `--pch-storage=disk` | Store precompiled headers on disk rather than RAM. Single biggest RSS reduction on large TUs; pays a small I/O cost | universally supported |

Strict win on the workloads loomworks targets — large C++ projects
with multi-GiB clangd RSS. Negligible cost on small codebases. Not
exposed in the user-config schema; a workload that hates it should
file an issue rather than reach for an undocumented escape hatch.

`--malloc-trim` is intentionally **not** in this set even though it
would be a real memory win on Linux glibc. Older clangd builds reject
unknown args outright — some vendor SDK clangd builds refuse to start
with `--malloc-trim`. Users on a modern clangd can add it via
`extra_args` (§12.1).

### 9.2 User-configurable (via §12 user options)

| Flag | Mapped from | Default |
|------|-------------|---------|
| `--clang-tidy` / `--clang-tidy=false` | `clang_tidy: bool` | `true` |
| `--background-index` / `--background-index=false` | `background_index: bool` | `true` |
| `--background-index-priority=<v>` | `background_index_priority: "low"\|"normal"\|"background"` | `"low"` |

The integration emits each of these unconditionally (with explicit
`=true`/`=false` for booleans) so the resolved cmd is self-describing
and immune to whatever the user already passed in their own `cmd`.
LLVM's `cl::opt` parser treats the last occurrence as authoritative,
so the appended form always wins.

### 9.3 Order

Flags are appended *after* both the user's base cmd and the dynamic
injections (`--compile-commands-dir`, `-j`):

1. user's base cmd (or integration default)
2. `--compile-commands-dir=<dir>` (when present)
3. `-j N` (when OOM step-down has kicked in)
4. always-on (§9.1)
5. user-configurable (§9.2)
6. `extra_args` from user.json (§12.1)

`extra_args` last so the user's own opinion overrides everything else.

## 10. OOM-adaptive `-j` step-down

The integration implements `on_unexpected_exit` (core spec contract
under §9 LSP integration restart policy). Per-root state tracks:

- `current_j` — the value appended to the cmd on the next start. `nil`
  before the first OOM means "leave the cmd alone" so the user's
  pristine arg list reaches clangd untouched.
- `retried_same_args` — one-shot flag for non-OOM crashes.

The first start for a root passes the cmd through verbatim — no `-j`
injection. On the first OOM we seed `current_j = 12` (a developer-
machine-friendly starting point) and append `-j 12` on the restart.
Each subsequent OOM halves the value (12 → 6 → 3 → 1). We don't bother
parsing or removing an existing `-j` from the user's cmd: clangd uses
LLVM's `cl::opt` parser where the last `-j` on the line wins, so a
plain append always overrides cleanly.

Decision table:

| Exit signature | Decision |
|---------------|----------|
| Linux signal 9 (SIGKILL) | OOM: seed `-j 12` on first, halve thereafter, restart |
| Windows exit code `0xC0000017` (STATUS_NO_MEMORY) | OOM: same |
| Windows exit code `0xC0000005` (access violation) | OOM heuristic: same (false positives are harmless — UI Reset puts it back) |
| Non-OOM, first occurrence | Restart once with same args |
| Non-OOM, second occurrence | Give up (lsp.lua notifies user) |
| OOM at `-j 1` | Give up (clangd needs more memory than fits) |

Adaptive state is in-memory only. Restarting nvim wipes `current_j`,
so the next session starts fresh from the user's cmd. A successful UI
`Reset` action (§12) calls `M.reset(root_dir)` which clears `_j_state`,
the cached `_resolved_cmd`, throttle attempts, and the generic lsp.lua
suppression flag — then re-enables clangd.

## 11. Log rotation

`cmd_factory` snapshots nvim's own LSP log file
(`vim.lsp.log.get_filename()`) on every clangd (re)start:

```
.log.5 ← .log.4 ← .log.3 ← .log.2 ← .log.1 ← copy(.log)
```

`LOG_KEEP = 5` snapshots are retained. We copy (rather than rename)
the live file because nvim's open handle stays attached to that path;
renaming is racy on Windows and on Linux would orphan the inode the
handle points at. Each snapshot captures everything nvim has logged
up to the moment of that restart, so the most recent one is the
postmortem to read after a crash.

Snapshots include other LSP servers' output too — the nvim log is
shared. That's an acceptable trade for not needing a clangd-specific
log capture wrapper. clangd is the most verbose server in practice
and the one most likely to die unexpectedly anyway.

## 12. User options (`user.json` → `lsp.clangd`)

A subset of clangd's behavior is configurable per-workspace via the
`lsp.clangd` block of `user.json` ([loomworks core §2.2](https://github.com/samienne/loomworks/blob/main/spec/core/three-file-model.md)). Edits land via the
status-page LSP section (§13) and persist to disk on every change.

### 12.1 Schema

```json
{
  "lsp": {
    "clangd": {
      "clang_tidy": true,
      "background_index": true,
      "background_index_priority": "low",
      "extra_args": []
    }
  }
}
```

| Field | Type | Default | Effect |
|-------|------|---------|--------|
| `clang_tidy` | bool | `true` | Emits `--clang-tidy=true/false`. Disable when clang-tidy noise is unwanted or memory cost outweighs the diagnostics |
| `background_index` | bool | `true` | Emits `--background-index=true/false`. Disable when you want clangd quiet on first open (no indexing storm) |
| `background_index_priority` | `"low"\|"normal"\|"background"` | `"low"` | Emits `--background-index-priority=<v>`. `low` keeps the foreground request loop responsive; `background` is even gentler but noticeably slows index completion |
| `extra_args` | `string[]` | `[]` | Appended to the cmd last, after every other injection. Use for anything not typed: `--query-driver=`, `--malloc-trim`, custom flags. Each entry is one argv element |

All fields are optional. Omitted fields use the default. Validation
behavior:

- Unknown keys: logged at WARN, silently ignored.
- `background_index_priority` not in the enum: logged at WARN, the
  default `"low"` is used.
- `extra_args` not a string array: logged at WARN, ignored entirely.

### 12.2 Restart behavior

Changing an option restarts every clangd client in the workspace so
the new cmd takes effect. The restart goes through the same
`mark_managed_stop` path as `on_active_set_changed` (§7), so the
generic LSP throttle (§9.6 in the core spec) sees it as a managed
stop and doesn't count it against the unexpected-death budget.

### 12.3 Storage

The `lsp.clangd` block lives only in `user.json`. It is **not**
publishable to `loomworks.json` — different developers on the same
project legitimately want different clangd settings (memory budget,
clang-tidy preference). The publish/working-copy model (§2.4) does
not apply.

## 13. UI Reset and option editor

The integration declares `reset(root_dir)` and `reset_label = "Reset
clangd -j"`. The LSPs section in the status page renders one row per
client whose integration exposes `reset` — pressing Enter calls it.
The action label flips to `(auto-restart suppressed)` when the user
has stopped the client (`:LspStop`); selecting the row in that state
also clears the suppression flag so the client comes back to life.

The LSP section also renders an **option editor group** at the top
of the section listing every clangd option from §12.1 with its
current value:

```
Server defaults (clangd)
  ▸ clang-tidy: on
  ▸ background-index: on
  ▸ priority: low
    extra args: (none)
```

Enter on a boolean row toggles. Enter on `priority` cycles through
the enum. Enter on `extra args` opens a `vim.ui.input` prompt with the
current value as a space-separated string; on submit the input is
tokenised on whitespace and stored as a string array. Empty input
clears the field; `D` (delete) also clears. Tokens with internal
whitespace need hand-editing in user.json — same limitation as the
project-side `cmd_array` editor. Every change calls
`Workspace:set_lsp_option("clangd", key, value)` which persists
user.json synchronously and restarts clients.

## 14. Environment inventory (`health_inventory`)

Declares `lsp:clangd` (category *language servers*) in its inventory companion,
loomworks' `lua/loomworks/integrations/inventory/clangd.lua` (plugin.md §9.3);
the editor integration does not carry it. The probe reports every clangd it finds,
one result each:

- on the executable search path, with the version from `clangd --version`;
- in Mason's install directory — the package `<data>/mason/packages/clangd`,
  located through its install receipt (`mason-receipt.json`: the binary its
  `bin` link names, the version from its source id — no spawn), where `<data>`
  is the editor's data directory (`stdpath("data")` in the editor; headless, the
  same directory computed from the platform rules and `NVIM_APPNAME`:
  `%LOCALAPPDATA%\<app>-data` on Windows, `$XDG_DATA_HOME/<app>` or
  `~/.local/share/<app>` elsewhere, `<app>` defaulting to `nvim`). A search-path
  hit inside `<data>/mason/` (an editor whose PATH carries Mason's `bin`) is the
  same installation and is listed once, as the Mason one.

The Mason directory rule is shared by every integration that looks there
(qmlls, the debug adapters). The compiler-sibling clangd a kit records (§2
`binary`) is a toolchain detail and is not listed separately. clangd is never a
workspace requirement ([loomworks core §16.33](https://github.com/samienne/loomworks/blob/main/spec/core/headless.md)). The Mason directory is probed even though
it is a Neovim-package-manager convention: it is a plain filesystem read, and it
is where most users' clangd and debug adapters live.
