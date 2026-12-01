-- scripts/sweep_test_lw.lua: which stale test lw processes `make test` kills
-- first (the path match, the orphan rule, the suspended check).

local sweep = dofile((vim.uv or vim.loop).cwd() .. "/scripts/sweep_test_lw.lua")

local ROOTS = { "C:/src/repo", "C:\\src\\repo\\.claude\\worktrees\\pin023" }
local LW = "C:\\src\\repo\\.claude\\worktrees\\pin023\\.lw-test\\loomworks\\lw\\abc\\lw.exe"

local function pids(found)
    local out = {}
    for _, f in ipairs(found) do out[#out + 1] = f.pid end
    return out
end

describe("sweep_test_lw", function()
    it("normalizes paths: slashes, case, \\\\?\\ prefix, trailing slash", function()
        assert.equals("c:/a/b", sweep.norm("C:\\A\\B\\"))
        assert.equals("c:/a/b", sweep.norm("\\\\?\\C:\\A\\b"))
    end)

    it("takes a command line's program, quoted or not", function()
        assert.equals("C:\\x y\\lw.exe", sweep.program('"C:\\x y\\lw.exe" daemon run --root C:/t'))
        assert.equals("C:/x/lw.exe", sweep.program("  C:/x/lw.exe daemon run"))
        assert.equals("", sweep.program(nil))
    end)

    it("selects an orphaned lw under a worktree's .lw-test, by image path", function()
        local found = sweep.select({ { pid = 10, ppid = 999, exe = LW, cmd = "" } }, ROOTS)
        assert.same({ { pid = 10, path = LW } }, found)
    end)

    it("selects by the command line when the image path is missing or empty", function()
        local cmd = '"' .. LW .. '" daemon run --root C:/Temp/nvim.0/x/1'
        assert.same({ 11, 12 }, pids(sweep.select({
            { pid = 11, ppid = 999, exe = nil, cmd = cmd },
            { pid = 12, ppid = 999, exe = "", cmd = cmd },
        }, ROOTS)))
    end)

    it("skips a process whose parent is alive", function()
        assert.same({}, sweep.select({
            { pid = 1, ppid = 0 },
            { pid = 10, ppid = 1, exe = LW },
        }, ROOTS))
    end)

    it("never selects another lw or another program", function()
        assert.same({}, pids(sweep.select({
            { pid = 20, ppid = 999, exe = "C:/Users/u/bin/lw.exe" }, -- the user's lw
            { pid = 21, ppid = 999, exe = "C:/wt/lw/x/.lw-test/loomworks/lw/abc/lw.exe" }, -- another checkout
            { pid = 22, ppid = 999, exe = "C:/Users/u/AppData/Local/nvim-data/loomworks/lw/abc/lw.exe" }, -- managed
            { pid = 23, ppid = 999, exe = "C:/src/repo/.lw-test/loomworks/lw/abc/nvim.exe" }, -- not lw
            { pid = 24, ppid = 999, exe = "C:/src/repo-other/.lw-test/lw.exe" }, -- prefix of another dir
            { pid = 25, ppid = 999, exe = "C:/Users/u/bin/lw.exe", cmd = '"' .. LW .. '" daemon run' }, -- image wins
            { pid = 26, ppid = 999, exe = "", cmd = "C:/Users/u/bin/lw.exe daemon run --root C:/src/repo/.lw-test/x" },
        }, ROOTS)))
    end)

    it("selects under the main checkout's .lw-test too", function()
        assert.same({ 30 }, pids(sweep.select({ { pid = 30, ppid = 999, exe = "c:/SRC/repo/.lw-test/lw" } }, ROOTS)))
    end)

    it("kills only when every thread is suspended", function()
        assert.is_true(sweep.all_suspended({ { state = 5, reason = 5 } }))
        assert.is_false(sweep.all_suspended({ { state = 5, reason = 5 }, { state = 5, reason = 6 } }))
        assert.is_false(sweep.all_suspended({ { state = 2, reason = 0 } }))
        assert.is_false(sweep.all_suspended({}))
    end)
end)
