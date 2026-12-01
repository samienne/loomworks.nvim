-- Kill stale test `lw` processes left behind by an earlier, killed test run.
-- `make test` runs it first:
--
--   nvim -l scripts/sweep_test_lw.lua
--
-- Windows only. libuv spawns a child suspended and resumes it once set up; a
-- test runner killed in between leaves the child (an `lw daemon run`)
-- suspended for good, so lw's idle exit can never reap it. A sweep at the end
-- of a run cannot help (the runner is what gets killed), hence one at the
-- start. Elsewhere libuv forks and execs, a child never starts suspended, and
-- the sweep does nothing.
--
-- A process is killed only when all of these hold:
--   * its program is `lw`/`lw.exe` under `<root>/.lw-test/`, <root> being a
--     working tree of this repository: one `git worktree list` names, or any
--     directory under `<common git dir>/../.claude/worktrees/` (a worktree git
--     no longer lists). The program is the image path, or the command line's
--     first word when the image path is empty (a process suspended at start
--     reports none);
--   * its parent process no longer exists (a live test run's processes have
--     their runner, editor or relay as parent);
--   * every one of its threads is suspended. A daemon a relay started detached
--     outlives its relay with no parent, yet another worktree's running
--     `make test` may still use it: only a suspended one is surely dead.
-- Never any other lw: the user's, a `C:/wt/...` build, the editor's managed
-- one. Prints one line per killed process and nothing else; it never fails
-- (`make test` ignores its exit status as well).
--
-- Required as a module (tests/sweep_test_lw_spec.lua) it only returns the
-- pure functions.

local M = {}

--- A path compared case-insensitively with forward slashes, no `\\?\`
--- prefix and no trailing slash.
--- @param p string?
--- @return string
function M.norm(p)
    p = (p or ""):gsub("\\", "/"):gsub("^//%?/", ""):gsub("/+$", "")
    return p:lower()
end

--- The program a command line runs: its first word, quoted or not.
--- @param cmd string?
--- @return string
function M.program(cmd)
    cmd = (cmd or ""):gsub("^%s+", "")
    return cmd:match('^"([^"]*)"') or cmd:match("^(%S+)") or ""
end

--- The `.lw-test/` path prefixes of the given working-tree roots.
--- @param roots string[]
--- @return string[]
function M.prefixes(roots)
    local out, seen = {}, {}
    for _, r in ipairs(roots) do
        local p = M.norm(r)
        if p ~= "" and not seen[p] then
            seen[p] = true
            out[#out + 1] = p .. "/.lw-test/"
        end
    end
    return out
end

--- The processes the sweep may kill, before the suspended check: an lw under
--- one of the roots' `.lw-test/` whose parent no longer exists.
--- @param procs {pid: integer, ppid: integer?, exe: string?, cmd: string?}[] every running process
--- @param roots string[] the repository's working-tree roots
--- @return {pid: integer, path: string}[]
function M.select(procs, roots)
    local live = {}
    for _, p in ipairs(procs) do live[p.pid] = true end
    local prefixes = M.prefixes(roots)
    local out = {}
    for _, p in ipairs(procs) do
        local path = (p.exe and p.exe ~= "") and p.exe or M.program(p.cmd)
        local n = M.norm(path)
        local base = n:match("[^/]*$")
        if (base == "lw" or base == "lw.exe") and not (p.ppid and p.ppid ~= p.pid and live[p.ppid]) then
            for _, pre in ipairs(prefixes) do
                if n:sub(1, #pre) == pre then
                    out[#out + 1] = { pid = p.pid, path = path }
                    break
                end
            end
        end
    end
    return out
end

--- Whether a process's threads (Win32_Thread ThreadState/ThreadWaitReason)
--- are all suspended: state 5 (Waiting) for reason 5 (Suspended).
--- @param threads {state: integer, reason: integer}[]
--- @return boolean
function M.all_suspended(threads)
    if #threads == 0 then return false end
    for _, t in ipairs(threads) do
        if t.state ~= 5 or t.reason ~= 5 then return false end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- The script

local function lines(cmd)
    local r = vim.system(cmd, { text = true }):wait()
    if r.code ~= 0 then return nil end
    return vim.split(r.stdout or "", "\r?\n", { trimempty = true })
end

local function ps_json(script)
    local r = vim.system({
        "powershell", "-NoProfile", "-NonInteractive", "-Command",
        "[Console]::OutputEncoding = [Text.Encoding]::UTF8; " .. script,
    }, { text = true }):wait()
    if r.code ~= 0 or not r.stdout or r.stdout:match("^%s*$") then return {} end
    local v = vim.json.decode(r.stdout)
    if type(v) ~= "table" then return {} end
    if v[1] == nil and next(v) ~= nil then v = { v } end -- a single object
    return v
end

local function roots()
    local out = {}
    for _, l in ipairs(lines({ "git", "worktree", "list", "--porcelain" }) or {}) do
        local p = l:match("^worktree (.+)$")
        if p then out[#out + 1] = p end
    end
    local common = (lines({ "git", "rev-parse", "--path-format=absolute", "--git-common-dir" }) or {})[1]
    if common then
        local top = M.norm(common):gsub("/[^/]*$", "")
        out[#out + 1] = top
        for name, kind in vim.fs.dir(top .. "/.claude/worktrees") do
            if kind == "directory" then out[#out + 1] = top .. "/.claude/worktrees/" .. name end
        end
    end
    return out
end

local function sweep()
    local procs = {}
    for _, p in ipairs(ps_json("Get-CimInstance Win32_Process | Select-Object "
        .. "ProcessId,ParentProcessId,ExecutablePath,CommandLine | ConvertTo-Json -Compress")) do
        procs[#procs + 1] = {
            pid = tonumber(p.ProcessId),
            ppid = tonumber(p.ParentProcessId),
            exe = type(p.ExecutablePath) == "string" and p.ExecutablePath or nil,
            cmd = type(p.CommandLine) == "string" and p.CommandLine or nil,
        }
    end
    local found = M.select(procs, roots())
    if #found == 0 then return end
    local filter = {}
    for _, f in ipairs(found) do filter[#filter + 1] = ("ProcessHandle='%d'"):format(f.pid) end
    local threads = {}
    for _, t in ipairs(ps_json("Get-CimInstance Win32_Thread -Filter \"" .. table.concat(filter, " OR ")
        .. "\" | Select-Object ProcessHandle,ThreadState,ThreadWaitReason | ConvertTo-Json -Compress")) do
        local pid = tonumber(t.ProcessHandle)
        if pid then
            threads[pid] = threads[pid] or {}
            table.insert(threads[pid], { state = tonumber(t.ThreadState), reason = tonumber(t.ThreadWaitReason) })
        end
    end
    for _, f in ipairs(found) do
        if M.all_suspended(threads[f.pid] or {}) and (vim.uv or vim.loop).kill(f.pid, "sigkill") == 0 then
            io.stdout:write(("sweep_test_lw: killed stale lw %d %s\n"):format(f.pid, f.path))
        end
    end
end

local script = _G.arg and _G.arg[0] and _G.arg[0]:gsub("\\", "/"):match("sweep_test_lw%.lua$")
if script then
    if package.config:sub(1, 1) == "\\" then pcall(sweep) end
    os.exit(0)
end

return M
