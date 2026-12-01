# Changelog

What changed in each release of loomworks.nvim, the Neovim plugin. Up to
0.1.x a release also shipped the `lw` runner; from 0.2.0 `lw`, the workspace
daemon and its protocol are released from
[samienne/loomworks](https://github.com/samienne/loomworks), with their own
CHANGELOG. The plugin's version is the newest release heading below
(`lua/loomworks/version.lua`).

<!--
How to write an entry (the same format as loomworks' CHANGELOG):

* Every change adds its items under `## Unreleased`, in the section that fits.
* Sections, each at most once per entry, in this order:
  Breaking, Upgrade notes, Added, Changed, Fixed, Security, Removed.
  Breaking and Upgrade notes are what a user must act on; lw shows them even in
  its shortest summaries.
* An item is one `- ` bullet (continuation lines indented by two spaces) that
  says what changed for the user, ending with the PR number: `(#79)`.
* ASCII only; Markdown only for `code spans`.
* Cutting a full release: rename `## Unreleased` to `## <version> - <YYYY-MM-DD>`,
  add a one- or two-sentence summary paragraph under the heading, and put an
  empty `## Unreleased` back on top. The release workflow refuses a full-release
  tag without its entry. Pre-releases have no entry of their own: they ship
  the Unreleased entry.
* Entries 0.1.29 to 0.1.39 were reconstructed from the git history after the
  fact.
-->

## Unreleased

### Fixed
- clangd no longer starts on a stale compile-commands database: a clangd
  not yet running for a project is held after a configure until `lw` has
  regenerated the database, and while a regeneration has failed; it starts
  with the new database as soon as it is current. A clangd already running
  keeps running (it reloads the database itself) and new buffers of the
  project join it; it is not restarted when the database turns current
  unless its compile-commands directory changed. Meanwhile the status page
  says why ("compile_commands regenerating", or "compile_commands
  generation failed: <error>") and the `loomworks_lsp` lualine component
  shows `(db stale)` / `(db failed)`. Needs `lw` 0.2.5 (#458).

## 0.2.5 - 2026-12-01

### Added
- The plugin pins `lw` 0.2.5: an unknown `lw` command suggests the closest
  one, `lw self-update` points at what changed, and the LSP configuration
  tells whether clangd's compile-commands database is current (`db_fresh`,
  `db_error`) (#457).

### Fixed
- A clangd started before the workspace's LSP state arrived (without its
  `--compile-commands-dir`) is now restarted with the database directory as
  soon as the state delivers it, instead of only when the next file is
  opened (#455).
- A C/C++ file of another workspace opened right after a cwd or session
  switch no longer starts the stock clangd (without the workspace's
  database) while the switch prompt is open: it is held until the switch is
  answered — loaded, it starts with the new workspace's database; declined,
  it gets the stock server (#456).

## 0.2.4 - 2026-11-30

### Added
- The plugin pins `lw` 0.2.4: a project's device log options can be set in
  its module section (`device_log` beside `device`), `lw run` no longer
  prints the daemon's not-routed line before a refusal, and the standalone
  `lw` keeps a tool's error output (#452).

## 0.2.3 - 2026-11-25

### Added
- The plugin pins `lw` 0.2.3: on a terminal, `lw build`, `clean`, `test`
  and `run` keep a live status line below the step output (turn it off
  with `--no-sticky` or `LW_STICKY=0`) (#451).

## 0.2.2 - 2026-11-23

### Fixed
- The plugin pins `lw` 0.2.2: a narrowed test run that executes no tests
  now reports NO TESTS RAN, and the rebuild notice after upgrading from
  0.1.x is clearer (#450).

## 0.2.1 - 2026-11-23

### Fixed
- The plugin pins `lw` 0.2.1: on Windows an `lw.cmd` of any earlier release,
  replaced by `lw bootstrap install` or `lw bootstrap upgrade` while it runs,
  now ends with lw's exit status instead of looping (#449).

## 0.2.0 - 2026-11-23

### Breaking
- The plugin is now only a client of the `lw` workspace daemon. It loads no
  workspace of its own: the status page, profiles, builds, launches, tests,
  devices and the language-server configuration all come from the daemon of
  the workspace, which the editor starts when none is running. There is no
  in-process fallback; without a usable `lw` the status page shows the
  workspace unloaded with the reason (#414).
- `lw`, the workspace daemon, the modules (cmake, meson, shell, typescript),
  the SDK providers and the workspace engine moved to
  [samienne/loomworks](https://github.com/samienne/loomworks), which publishes
  `lw` from 0.2.0 on. This repository now holds only the Neovim plugin (#414).
- The editor speaks daemon transport 1 only, the transport `lw` 0.2.0
  restarted at. A pre-0.2.0 `lw` (transports 10 and 11) is incompatible: the
  editor does not observe its daemon and names it a pre-0.2.0 `lw` in the
  reason. Observation through the old broadcasts is gone. The plugin pins
  `lw` 0.2.0-beta.6, the first release on transport 1 (#432).

### Upgrade notes
- The plugin provisions its own `lw`: when neither `LOOMWORKS_LW` nor the
  setup option `binary.path` names one and no compatible `lw` is on `PATH`, it
  downloads the release it pins, verifies it against the release's signed
  checksums, and installs it under Neovim's data directory (`loomworks/lw/`).
  The setup option `binary` also takes `prefer = "managed"` (the downloaded
  `lw` before one on `PATH`), `download = false`, `release_url` (a mirror),
  `channel` (`stable` or `unstable`) and `source` (a loomworks source tree,
  for development) (#414).
- Remove `log_level`, `user_prefs_root` from your `setup()` call: they are no
  longer read. Calls of `require("loomworks").get_setup_error()` must go (#414).

### Added
- The plugin-managed `lw` now also covers Linux arm64 (`lw-linux-arm64`) and
  Intel macOS (`lw-macos-x86_64`), published from lw 0.2.0-beta.5. On a
  platform without a published `lw` (such as Windows arm64), or with a pinned
  release that has no build for it, `:checkhealth loomworks` says so and names
  the supported platforms (#431).
- `:LoomworksDaemon [connect|status]`: `connect` connects the editor to the
  workspace daemon, starting one when none is running; `status` shows the
  daemon's runtime line and the `lw` a launch would use (#414).
- In a repository whose pin is ignored (`lw pin ignore`, lw 0.2.0-beta.12),
  the status page's Runtime line shows it: "pin ignored: pinned <version>,
  running <lw> <version>", noting when no `lw` is on `PATH` and the editor's
  own `lw` runs (#441).

### Changed
- When the workspace daemon cannot be started, or the pinned `lw` cannot run
  the editor's relay, the Runtime line names the fixes to run: `lw pin
  ignore`, `lw bootstrap upgrade` and `lw reset --state` (#441).
- The plugin finds workspaces in lw 0.2.0's layout, where a workspace's own
  files live under `.lw/` (`.lw/user.json`, `.lw/cache.json`,
  `.lw/workspace.log`, `.lw/build/`) instead of `.nvim/loomworks.*`, as well as
  workspaces of earlier releases: auto-load's cache check, the language-server
  hold and `:LoomworksLog` look for the `.lw/` name first. Moving the files is
  lw's (it copies them on first use); the plugin never does. The orphaned-items
  section now shows a build directory relative to the workspace root. The
  plugin pins `lw` 0.2.0-beta.7, the first release with the `.lw/` layout
  (#433).
- The plugin pins `lw` 0.2.0-beta.8, whose `lw run` resolves the launch
  target before building, builds only that target and the projects it
  depends on, and stops before any build when no target resolves (a named
  target that matches nothing gets one configure re-run first). The editor's
  run and debug launches already built only the launch target and are
  unchanged (#434).
- The plugin pins `lw` 0.2.0-beta.9, which adds `lw --no-input run
  <profile>`: run that profile's default target without a prompt. The
  editor's launches are unchanged (#436).
- The plugin pins `lw` 0.2.0-beta.10: `lw run`, debug launches and target
  builds that name no target now refuse before configuring when the profile
  has no stored default target (the sole-executable fallback is gone). In
  the editor, a profile with a single executable and no stored default
  opens the target picker once, then stores the choice (#437).
- The plugin pins `lw` 0.2.0-beta.11: in a repository whose `lw.pin` pins an
  `lw` older than 0.2.0-beta.7 (workspace state in `.nvim/`), a newer `lw`
  now refuses commands that would read or write workspace state and points
  to the repository's pinned launcher or `lw bootstrap upgrade` (#438).
- The plugin pins `lw` 0.2.0, which (with beta.12) adds `lw pin
  ignore` and `lw pin follow` (run the lw you invoke instead of the pinned
  release in one checkout) and `lw reset --state` (delete only the build and
  health caches). `lw self-update` now keeps the channel on failure and
  `lw status` names old files left in `.nvim/`; the refusal for a `.lw/` and
  `.nvim/` state mismatch now names both copies and the older lw. clangd's compile database now
  maps cl-style `/Wall` to `/W4` (existing databases are rebuilt). With the
  pin ignored, the editor's daemon relay hands off to the lw on your search
  path, overriding `binary.path` (only `LOOMWORKS_LW` is run as is) (#440,
  #441, #442, #444, #445, #446, #447, #448).
- `:LoomworksCompileCommand` and `compile_command_for_file()` now always
  refuse: "compile command: not available with the workspace daemon" (#414).
- The status page's `N` (create workspace) and `create_workspace()` now
  refuse and point at `lw init`: "creating a workspace is not available with
  the workspace daemon - run lw init in a terminal" (#414).

### Fixed
- `:LoomworksInit` in a directory with no workspace, and `N` on the status
  page, now run `lw init` themselves in a terminal window, with the same `lw`
  the plugin uses for the workspace daemon (the plugin-managed one when no
  `lw` is installed, and an incompatible `lw` on PATH skipped as for the
  daemon), and load the new workspace when it succeeds. They used
  to refuse and tell you to run `lw init` in a terminal, which a plugin-only
  install could not do (#427).
- The editor's plugin-managed `lw` could not start: a release `lw` before
  0.2.0-beta.3 carried no Lua of its own. The plugin now pins the
  self-contained `lw` 0.2.0-beta.3, whose executable carries its own code, and
  downloads nothing else. It no longer inherits an exported `LOOMWORKS_LUA`
  or `LOOMWORKS_INSTALL_DIR` from the editor's environment (an `lw` you
  installed or named still does). A `<data>/loomworks/bundle/` folder left by earlier
  development builds is no longer used and can be deleted (#414, #423).
- `L` on the status page now reconnects when the editor could not reach the
  workspace daemon (for example after fixing an `lw.pin` that named an old
  `lw`, or installing `lw`), as `:LoomworksDaemon connect` does. It used to
  try a toolchain rescan that could not run, so only restarting Neovim
  helped (#439).

### Removed
- The setup options `log_level` and `user_prefs_root`, and
  `get_setup_error()` (#414).
- From the status page: the build-directory lock list, force-releasing a
  lock, and "Reset all task & lock state". Locks are the daemon's; `lw unlock`
  and `lw reset` handle a stuck one (#414).
- The editor's own overseer task runner: builds, configures, cleans and tests
  are daemon tasks, shown in overseer as they run; the editor no longer
  generates or runs module tasks itself (#414).
- neotest support: the `loomworks` neotest adapter only refuses, pointing to
  the loomtest explorer, which shows the daemon's tests (#414).
- The editor-side removal of build directories (`wipe_build_dir`): deleting,
  cleaning and resetting run in the daemon (#414).
- These public functions of `require("loomworks")`, which drove the editor's
  own workspace: `after_deletions`, `cancel_task`,
  `cancel_tasks_for_profile`, `cancel_tasks_for_project`,
  `create_operation`, `delete_user_prefs`, `execute_deletion`,
  `find_running_tasks_for_items`, `force_release_build_dir_lock`,
  `get_active_tasks`, `get_build_dir_locks_info`, `has_pending_deletions`,
  `has_running_tasks`, `lsp_ready`, `nuke_cache`, `record_task_result`,
  `reload_config` and `rescan_tools` (#414).
- The setup option `binary.source`: the plugin no longer runs any `lw` with
  a Lua source tree (`LOOMWORKS_LUA`). To run a development `lw`, build it in
  a loomworks checkout (`make install`) and set `binary.path` to that
  executable. A `binary.source` still in the setup is ignored with a warning
  (#435).

## 0.1.49 - 2026-10-19

`lw build`, `lw run`, `lw test` and `lw clean` take `-v` / `--verbose`, which
prints every command a step runs under its header.

### Added

- `-v` / `--verbose` on `lw build`, `lw run`, `lw test` and `lw clean` prints
  every command a step runs under its header: configure, build, clean and test
  commands with their directory and environment overrides, the build
  directories a clean removes, deploy copies, and on a device run every device
  command. On a run or a test it covers the dependency build too. The
  environment line shows only what a step adds: a variable equal to the
  inherited one is left out, and one that extends it shows the added part with
  the inherited part as `$NAME` (e.g. `PATH=C:\gcc\bin;$PATH`). Before the
  command, `lw -v` is still the version (#273).

## 0.1.48 - 2026-10-16

`lw` highlights its own output: step headers, configure reasons, outcomes,
failures and warnings stand out from the tool output, with new `--color` and
`--no-color` options. `lw status` lists the linked git worktrees, and a pinned
repository names its version once and announces a fetch only when it downloads.

### Added

- `lw` highlights its own lines: step headers (`==> [build] ...`), configure
  reasons, `BUILD OK` / `TESTS OK` and the other outcomes, failures and
  warnings, so a build's phases stand out from the tool output. New global
  options `--color=auto|always|never` and `--no-color`; `auto` checks standard
  output and standard error separately, and an empty `NO_COLOR` no longer turns
  color off. Build tool and program output is never touched; a repository
  pinned to an older `lw` gets the options dropped, not passed on (#270).

- `lw status` lists the repository's linked git worktrees in a short `Worktrees`
  section (path, branch, main and current markers, whether loomworks is set up
  there), capped like the other sections with a pointer to `lw worktree`. It is
  left out when there are no linked worktrees or git does not answer (#255).

### Changed

- `lw project show`: the project's tests row reads `none project-wide` instead of
  `none` when the project has no project-wide saved test targets, so it no longer
  looks like there are no tests when a configuration has its own (#252).
- In a repository with `lw.pin`, workspace commands print `loomworks <version>
  (pinned)` to stderr instead of always claiming to fetch; `fetching loomworks
  <version> (pinned)...` appears only when the pinned release is really
  downloaded, including on a first run through `lw.sh` / `lw.cmd` (#262).

## 0.1.47 - 2026-10-15

`lw project show` without a name shows the only project, and lists a
configuration's saved test targets only when it has some. The end-of-run
`lw test` summary names the failing tests.

### Changed

- `lw project show` lists a configuration's saved test targets only when it
  has some; the project row still always shows. (#242)
- `lw project show` without a name shows the only project, or lists the
  projects when there are several. (#247)

### Fixed

- `lw test`: the end-of-run summary names a failed step's failing tests, like
  the step's own line (at most 10, then `and K more`). (#248)

## 0.1.46 - 2026-10-14

`lw project show` lists each configuration's saved test targets. A failed
test step's summary keeps its passed, skipped and disabled counts.

### Changed

- `lw project show` always prints the project's saved test targets row, with
  `none` and the `lw test-target add` form when there is no project-wide list,
  and prints each configuration's effective list with its source (for example
  `inherited from Tests`). (#237)

### Fixed

- A failed `lw test` step now keeps its counts in the summary, e.g.
  `FAILED (exit status 1, 1 failed test, 364 passed, 2 skipped)`, in the step line
  and the per-profile summary, on a host or a device. Before, only the failure
  reasons were shown. A step without per-case results keeps its line. (#238)

## 0.1.45 - 2026-10-14

`lw test --no-build` runs the tests against the existing build, for projects
whose build always redoes slow steps. Test summaries now count disabled and
skipped gtest tests apart from passed ones. The status page header shows the
real loomworks version.

### Added

- `lw test --no-build` runs the tests against what is already built: nothing
  is configured, built or deployed (meson runs `meson test --no-rebuild`). An
  unconfigured project or an unbuilt test executable fails the run before
  any test starts, listing each one; a build that may be stale
  (configuration changed, last build failed) gets a note. Works with
  `--saved`, `--discovered` and `--target`. (#228, #234)

### Fixed

- `lw test`: a disabled gtest test (`DISABLED_`) is no longer counted as
  passed, and skipped (`GTEST_SKIP`) and disabled tests are counted apart
  from passed ones, both in a test executable's result line and in the saved
  test targets' summary, e.g. `1009 tests passed, 2 skipped, 1 disabled`.
  (#225)
- Test results: a failure, skip or error inside a testcase written on a
  single line of the results XML is no longer counted as passed. (#225)
- Status page: the header shows the running loomworks version (e.g.
  `0.1.44`, or `0.1.44+dev` in a source checkout) instead of a stale
  `0.0.1-dev`. (#232)

## 0.1.44 - 2026-10-14

A configuration can now list saved test targets that plain `lw test` runs
after the project's own tests, and clangd only uses a compile database
configured on this machine, so it no longer guesses flags from stale ones.
`lw test` no longer hangs on huge failure output, and the test explorer
shows every project's tests again.

### Added

- New lualine component `loomworks_lsp`: placed next to `lsp_status`, it
  shows `(unconfigured)`, `(no db)` or `(ws error)` in red when loomworks
  withholds clangd for the buffer. `buf_status()` gains an `lsp` field and
  `loomworks.lsp_buf_state(bufnr)` returns the same per-buffer status. (#191)
- Saved test targets: a configuration (or a whole project) can list test
  programs in `tests` - a build target or a launch configuration, as
  `"Name"`, `["Name", "arg", ...]` or
  `{ "name": "Name", "args": [...], "working_dir": "..." }` (args and
  working_dir take `${...}` variables; a name may repeat with different
  args) - and plain `lw test` runs them after the
  project's ctest / `meson test` run, on a device for a cross-compiling
  profile. `--saved` / `--discovered` run only one kind, `lw test --list`
  shows the plan (and whether each entry is a target or a launch) without
  building, and `lw test-target add/remove/clear` edits the lists
  (`add --working-dir <dir>` writes the table form). A build-target entry
  runs in the project directory unless its working_dir says otherwise, and
  the new `${target_dir}` variable names the directory holding the
  executable being run (launches with a target, saved entries,
  `lw test --target`, which also takes `--cwd <dir>`). The status page shows
  a read-only `Tests:` line, and the test explorer and neotest pick the saved
  targets up. (#208)
- The deploy editor offers `${target_dir}` in its destination segment picker
  for a project's deploy steps (not for a command launch's, where it is
  unavailable). A project-level step also runs for the project's command
  launches, so a project-level destination using `${target_dir}` fails the
  deploy of a command launch. (#214)

### Changed

- `lw test --target` now passes the results option (e.g. `--gtest_output`)
  first, before the entry's arguments and the arguments forwarded after
  `--`: program, results option, args. Before, the results option came
  last. (#208)
- Inside a workspace, clangd only gets a compile database from the active
  configuration as configured on this machine. A stale
  `compile_commands.json` in a build directory that is not configured here
  (never configured, reset, or copied from elsewhere) is no longer used, and
  a buffer under the workspace root with no usable database gets no clangd
  client at all instead of one that guesses flags. clangd starts by itself
  once the database exists (configure finishes, or you switch to a
  configured profile) and stops when you switch to an unconfigured one.
  This needs loomworks' default clangd setup, or your own `vim.lsp.config`
  + `vim.lsp.enable` (Neovim 0.11+). Files outside the loaded workspace,
  including a file of another workspace that is not loaded, keep your
  stock clangd. (#191)
- Deleting or resetting a build directory (editor `D`, `lw reset`,
  orphan delete) now also removes the compile database loomworks generated
  from it under `.nvim/cache/cc/`, and nuke (`<C-n>`, `lw nuke`) removes the
  whole `.nvim/cache/cc/` area. Nothing else under `.nvim/cache/` is touched;
  a database still used by another build directory is kept, and nothing is
  removed through a symbolic link or junction (nuke refuses entirely if the
  area is one). (#191)
- The winbar marker for an unconfigured configuration is now red, and a
  profile whose configurations disagree (`mixed`) is amber. The status page
  says "clangd withheld" with the reason. (#191)
- The lualine/winbar status markers now take only the colour of their
  highlight group and keep the lualine section's background; the text after
  a marker no longer falls back to the plain statusline/winbar colours. (#191)
- Configuring a profile in the editor now runs configure for every
  configuration of the profile, including ones already configured, instead
  of skipping them; one in an unknown state still has to be cleaned or
  deleted first. Its progress finishes only when those configures have run,
  even if they had to wait for a build in progress. Building still configures
  only what needs it. (#196, #199)

### Fixed

- `lw run --cwd` on a target that runs on a device is now a usage error
  (exit 2) naming the target, like `lw test --target --cwd`, instead of
  exit 1. (#211)
- `lw test` no longer hangs for hours parsing a results file with a very
  large failing test case (for example an assertion failing many thousands
  of times in a loop). (#209)
- `lw test` notes a project whose kit builds for a device and that has no
  saved test targets, instead of skipping it silently, and says how to
  include it (`lw test-target add`). (#214)
- `lw run --cwd` and `lw test --target --cwd` on a module-declared device
  launch target are now a usage error (exit 2), as for a cross-built device
  target. (#214)
- Test results keep at most 1 MiB of each test case's failure message and
  output; longer captures are cut at a line boundary and end with
  `... [truncated: N more bytes]`. (#214)
- The test explorer shows the tests of every project in the active profile
  again; when every project's tests were already discovered it showed only
  the first project's tests. (#218)

## 0.1.43 - 2026-10-07

`lw export` and `lw import` carry a workspace configuration to another
machine, `lw` and the editor no longer overwrite each other's saves, and the
CLI's help, hints and exit codes are complete and consistent. `lw update` is
gone (use `lw bootstrap upgrade` or `lw self-update`), and an unknown command
now exits 2.

### Upgrade notes
- Scripts or CI that run `lw update` must switch to `lw bootstrap upgrade`
  (move a repository's pin) or `lw self-update` (update lw itself); `lw update`
  now fails with exit code 2. (#89)
- An unknown command (`lw frobnicate`) now exits 2, not 1, like every other
  usage error; scripts that test for exit code 1 must accept 2. `lw --check`
  (and any other option in place of a command) is an unknown option: use
  `lw status --check`. (#90)

### Added
- `lw export` prints the whole workspace configuration as a `loomworks.json`
  (local items included, machine-local settings never) without writing
  anything; `--published` prints exactly what `lw publish` would write,
  `--no-profiles` leaves profiles out, `-o <file>` writes a file. (#93)
- `lw import <file>` (or `-` for stdin) replaces the working configuration with
  an export from another machine: it shows what changes and the program
  settings it will trust, asks (`--yes` to skip, `--dry-run` to only look),
  keeps this machine's own settings, publishes nothing, deletes no build
  directories, and saves the previous working copy as a timestamped `.bak`.
  (#93)

### Changed
- `lw import`: an item the working copy already has keeps its intent (local or
  local+shared); only new items take theirs from `loomworks.json`. Exporting
  and importing on the same workspace no longer turns shared items local.
  `--shared` and `--local` still override. (#102)
- `lw import` keeps the workspace's own name instead of taking the exported
  one; the summary shows the export's name when it differs, and the new
  `--take-name` option adopts it. (#104)
- `lw import` replaces a working copy that is not signed by this machine (for
  example one written by an older `lw` in a worktree) instead of refusing:
  `--dry-run` always works, and a confirmed import replaces the file unread,
  keeping a backup and none of its settings. (#102)
- The working copy and the build cache record the loomworks version that wrote
  them. A file whose format is newer than the running loomworks understands is
  never rewritten: the workspace is not loaded and the message asks you to
  update loomworks (it no longer offers to reset the cache or delete the
  working copy). A file from a newer loomworks with the same format loads with
  a one-time warning. (#94)
- A save that finds the working copy changed on disk by another `lw` or the
  editor since it was read writes nothing, reloads the file and reports that
  the change must be redone (an error in the editor; `lw` exits with 1). (#94)
- `lw status` ends with the everyday commands (build, run, test, clean,
  reset, health, pull, worktree add, publish) and points at `lw help`; outside
  a workspace it points at `lw help` too. (#90)
- A fresh git worktree with no profiles is told that `lw pull` copies the
  main checkout's profiles. (#90)
- Next-step hints: `lw init` names `lw project add`; `project add` and
  `config add` name the `lw configset create`/`map` and `lw config list`
  commands; `configset create` and `profile create` hints name `lw tools`;
  `profile create` names `lw build <profile>` and `lw profile select`;
  an empty `lw profile list` names `lw profile create`; `lw worktree` names
  `lw worktree add`; `lw install` ends with `lw init` / `lw help`. (#90)
- `lw profile show` names a non-active profile in its hints (they used to
  act on the active one), adds `lw test` and `lw reset`, and offers
  `lw profile describe` when the profile has no description. (#90)
- `lw help` lists every command and sub-command (`unlock`, `profile set`,
  `launch rename`, ...), indexes the help topics, and the help topics document
  every accepted option (`run --working-dir`, `launch add --cwd`,
  `device clean --no-wait`, `profile create -a`, `-v`/`--version`, the
  `release-notes` setting, ...). (#90)

### Fixed
- The `unstable` update channel picks the highest release version instead of
  the most recently published one, so a full release published after a newer
  pre-release no longer moves `lw self-update` back down to it. (#165)
- A program argument that looks like a global option (`--dev`, `--no-pin`,
  `--no-input`, `--local`, ...) is passed to the program again instead of
  being taken by lw: after `--`, and after `lw launch add`'s command (or
  `--from-target <t>`). Before, e.g. `lw launch set App demo -- --dev` failed
  with "development source requested but no directory is configured" (that
  error now hints to put such a flag after `--`). On `lw launch set` and the
  set-value commands (`lw config|project|profile|settings set`) `--` is the
  escape: every token after it is an argument or the value, verbatim. A
  program's `--help` (`lw launch add app x node --help`) is stored, not
  answered. (#164)
- Read-only commands (`lw status`, `lw profile list`, `lw export`,
  `lw import --dry-run`, `lw health`, ...) and the editor no longer rewrite a
  build cache written by an earlier loomworks (unsigned) when they load the
  workspace: it is ignored in memory and replaced only by the next command
  that writes the cache. (#104)
- The `lw import` summary printed the active profile twice; it now appears
  once, under the table. (#104)
- The `lw import` summary now lists everything the import resets: each intent
  change, whether the active profile is kept, and the device selections and
  fill values dropped with removed profiles. It warned that the next
  `lw publish` would remove items from `loomworks.json` when there was no
  `loomworks.json` (and labelled it `--local` without that option); the warning
  now appears only when the file exists and items would really be removed,
  and names them. (#102)
- When no profile was active before an import, the `lw import` summary said
  nothing about it and the closing "no active profile" hint read as if the
  import had cleared one. The summary now says `active profile: none
  (unchanged)` and the hint says none was active before. (#103)
- A build recorded by `lw build` while the editor was open could be lost: the
  editor's next save of the build cache overwrote it. Saves now merge with the
  cache on disk, keeping the other process's build records. (#94)
- A configuration, profile or project change made with `lw` while the editor
  was open could be silently undone by the editor's next save of the working
  copy (and the other way round). (#94)
- A build cache or working copy written by a newer loomworks was read as
  empty by an older one when it changed while loaded, and the next save
  dropped its contents. (#94)
- `lw publish`'s "loomworks.json is empty" note now judges exactly what was
  written. (#93)
- Outside a workspace, a mistyped command or option reported "no
  loomworks.json found" instead of the typo. (#90)
- `lw profile remove` pointed at `lw clean`, which cannot reach a removed
  profile's build directories; it now names `lw reset --all`. (#90)
- The `lw help` quickstart called `profile create`'s operand `<name>`; it is
  the configuration set. `lw config` with an unknown sub-command now lists
  `describe` too. (#90)
- `lw status --check` outside a workspace exited 0, so a misconfigured CI gate
  passed silently; it now exits 1 (same page as plain `lw status`) (#92)
- A project whose module is not installed, or is refused for an interface
  version mismatch, lost its `configurations` on `lw publish` and whenever the
  working copy was saved. They are now kept unchanged, and load normally once
  the module is available. (#95)
- When git took longer than 1.5 s to answer, `lw status` and `lw health` said
  "git unavailable" outside a workspace and, inside a git worktree, silently
  dropped the `lw pull` offer. They now say git timed out and point at
  `lw worktree` (or `lw pull`), which wait longer; `lw worktree`, `lw worktree
  add` and `lw pull` likewise report a git that does not answer within 30 s as
  a timeout, not as "git is not available" or "not in a git repository". (#98)

### Removed
- `lw update`, deprecated since 0.1.37. Use `lw bootstrap upgrade` (or
  `lw bootstrap install --version <x.y.z>`) to move a repository's pin, and
  `lw self-update` to update lw itself; `lw update` now only names these and
  exits 2. (#89)

## 0.1.42 - 2026-09-30

A small polish release: after an update, the list of what changed is the last
thing `lw self-update` prints.

### Changed
- `lw self-update` prints its "what's new" lines last, after the host-binary
  line. (#87)

## 0.1.41 - 2026-09-30

Release notes are now built in: `lw release-notes` shows what changed, offline,
and `lw self-update` tells you what is new after an update.

### Added
- `lw release-notes` prints what changed in each release, offline, from the
  release you run: the three newest by default, `--since <version>`, `--all`,
  `-n <N>`, one `<version>`, or `--json`.
- After `lw self-update` installs a newer release, it lists what changed since
  your previous version. The first interactive run after an update that did not
  show this prints a one-line pointer to the notes instead. Silence both with
  `lw settings set release-notes off` or `LOOMWORKS_RELEASE_NOTES=off`.
- `lw bootstrap upgrade` names the command that shows what changed between the
  old and the new pinned release.

## 0.1.40 - 2026-09-30

`lw health` now focuses on what your workspace uses, launch configurations can
be described and renamed, and a mistyped option is an error instead of being
ignored.

### Upgrade notes
- `lw health` without arguments now reports only what the current workspace
  uses; run `lw health --all` for the full report you got before. (#79)
- A command given an option it does not know now exits with status 2 instead of
  ignoring it. Arguments for the program or build tool belong after `--`. (#83)
- `lw run --dry-run` no longer builds; use `--print` to build first and then
  print the command. (#85)

### Added
- `lw health` scope and areas: plain `lw health` checks only the tools, SDKs and
  editor tools the workspace uses (over every profile), `--all` checks
  everything with the relevant items marked, and area names narrow a run
  (`lw health toolchains cache`). (#79)
- Launch configurations take an optional description (`lw launch describe`,
  `lw launch add --description`), shown in `lw launch list` and `lw target`;
  `lw launch rename` (alias `mv`) renames one and updates every profile that
  uses it as its default target. (#78)
- `lw self-update --channel <name>` saves the channel for later runs, like
  `lw settings set channel <name>`; `lw version` marks a prerelease bundle.
  Saving needs this release's lw binary: from an older binary, select the
  channel once more after the update. (#84)

### Fixed
- An unknown option is a usage error that names it and points at
  `lw help <command>`; a mistyped option can no longer fall through to a build
  or a launch. (#83)
- `lw run --dry-run` changes nothing: no build, no deploy, no execution; it
  prints the resolved command like `--print`. (#85)
- Saving from an editor dialog keeps every field the dialog does not edit
  (configuration env and compiler-family overrides, a launch's device block, a
  configuration set's description on rename). (#75)
- `lw status` and `lw configset list` cut long lists at whole names and fit
  narrow terminals. (#74)
- Ctrl-C through `lw.cmd` no longer leaves cmd.exe asking "Terminate batch job
  (Y/N)?", and the pin redirect waits for the pinned lw to finish its cleanup.
  Refresh the launcher with `lw bootstrap install`. (#76)
- `lw worktree` and `lw pull` wait for a slow git instead of reporting that git
  is missing. (#80)
- Creating a build directory tolerates another process creating the same
  directory at the same time. (#81)
- Test-suite flakes on Windows CI. (#77)

## 0.1.39 - 2026-09-30

Projects, configurations, configuration sets and profiles can carry git-style
descriptions; device runs clean up after interrupts.

### Added
- Optional descriptions for projects, configurations, configuration sets and
  profiles: the first line is shown as a summary in lists, the rest in detail
  views. Set them with `lw <project|config|configset|profile> describe` or `-m`
  when creating, or from the editor. (#72)

### Fixed
- Ctrl-Break, closing the console and hangup stop a device program like Ctrl-C
  does, and a later run reaps a device program left behind by a hard-killed or
  disconnected run. (#69)
- A configuration rename keeps every declared field (variables, languages,
  compiler-family overrides). (#70)

### Security
- Workspace names can no longer inject items into the lualine / winbar
  component. (#71)

## 0.1.38 - 2026-09-29

New release bundles keep working on older lw binaries.

### Fixed
- Bundle-routed commands failed with "module 'boot.help' not found" on lw
  binaries older than 0.1.34 after `lw self-update`; they work again on every
  binary back to 0.1.2, and CI checks each release against old binaries. `lw
  health` says when your lw binary predates self-update and needs one manual
  reinstall. (#68)

## 0.1.37 - 2026-09-29

`lw bootstrap` becomes a status page, with `install` and `upgrade` to write and
bump a repository's pin.

### Upgrade notes
- `lw update` is deprecated: use `lw bootstrap install --version <x.y.z>` or
  `lw bootstrap upgrade`. (#67)

### Added
- `lw bootstrap` shows the pin, the launchers and the repository metadata
  without writing anything; `lw bootstrap install` converges a repository to a
  correct pin and launchers; `--pin-only` pins without launchers;
  `lw bootstrap upgrade` pins the newest release. (#67)

## 0.1.36 - 2026-09-29

Polish for repository launchers and pins.

### Added
- `lw health` checks the repository launcher and pin (hashes, launcher
  generation, line endings, ignore rules, stale cached binaries). (#66)
- `lw bootstrap` maintains `.gitignore`, `.gitattributes` and the executable
  bit of `lw.sh`, and launchers retry interrupted downloads. (#66)

### Fixed
- An lw built from source verifies official releases: the production release
  key is embedded in the source. (#66)

## 0.1.35 - 2026-09-28

Launcher and test-run fixes.

### Fixed
- `lw.cmd` calls Windows system tools by absolute path, so Git Bash's `find` on
  PATH no longer breaks downloads. (#64)
- `lw test` on a fresh clone no longer runs a full build before a test runner
  that rebuilds its own targets. (#63)

## 0.1.34 - 2026-09-28

Run and test cross-built programs on devices, and workspace trust.

### Added
- Run and test cross-built programs on a device (`lw device`, `lw run` and
  `lw test` on device targets), through SDK-provided runners. (#62)
- Workspace trust: lw signs the `.nvim` state it writes on this machine and
  asks before using a working copy it did not sign (`lw trust`, `lw nuke`). (#58)

## 0.1.33 - 2026-09-28

Git submodule support and build argument forwarding.

### Added
- `lw health` reports git submodule drift: checked-out versus recorded commit,
  recorded commit versus the tracked branch, uninitialized nested
  submodules. (#61)
- `lw build <profile> --target <name>` builds one target (repeatable). (#59)

### Fixed
- lw and the editor find the superproject's workspace from inside a git
  submodule. (#60)
- `lw build -- <args>` passes the arguments to the native build command,
  including MSVC builds wrapped in vcvars. (#59)

## 0.1.32 - 2026-09-27

Hardening against untrusted repository files.

### Security
- Repository files can no longer reach module loading or process creation:
  plugins load only from the runtime path, bare program names resolve to
  absolute PATH entries, pinned bundles and binaries are provisioned by hash
  into the per-user data directory, and terminal control characters in data
  are escaped. (#57)

## 0.1.31 - 2026-09-27

`lw health` becomes a full "is this machine ready?" check.

### Added
- `lw health` lists every tool loomworks knows (build tools, compilers,
  compiler caches, language servers, debug adapters, SDKs, plugins, lw itself),
  found or missing, and which of them the workspace requires; `--verbose` and
  `--json`. (#56)

### Fixed
- `lw install` replaces a running lw instead of writing over it. (#55)

## 0.1.30 - 2026-09-25

Fixes from real-project testing of 0.1.29.

### Added
- `lw profile select <name>` works without a terminal, and `--none` clears the
  active profile. (#54)

### Changed
- Non-interactive `build`, `test`, `run`, `clean` and `reset` never infer a
  profile; name it explicitly (`lw profile query` helps scripts pick one). (#54)

### Fixed
- MSVC /Zi compatibility findings follow CMake re-runs; CMake presets are
  filtered by host condition; configuration values are validated. (#54)

## 0.1.29 - 2026-09-24

Compiler caching, `lw health`, and a self-update that also updates the lw
binary.

### Added
- Compiler caching with ccache or sccache for cmake and meson (`cache` policy:
  auto, ccache, sccache, off); `lw help cache`. (#49)
- `lw health` lists suggestions for the workspace and this machine. (#49)
- A configuration `env` field, with inheritance. (#49)
- `lw self-update` also replaces the lw binary with the same release's, after
  verifying it against the signed hash list; `lw version` reports the binary's
  release. (#52)
- `lw build --reconfigure`, and every configure says why it runs. (#49)

### Fixed
- A reconfigure applies every configure-input change. (#49)
- `lw <command> --help` shows help instead of running the command. (#52)
- On Windows, a `lua/` directory beside `lw.exe` can no longer shadow lw's own
  boot modules. (#53)
