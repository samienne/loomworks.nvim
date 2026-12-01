--- Tests for the clangd-specific OOM-adaptive restart policy. We test
--- on_unexpected_exit directly with synthetic exit infos so we don't
--- need an actual clangd process — the only thing that matters here
--- is "given this exit code + signal + prior state, what does it
--- recommend next?"

-- Load lsp.lua FIRST so its bottom-of-module discover() doesn't try to
-- pcall(require, "...clangd") at the exact moment we're mid-loading
-- clangd ourselves. After lsp.lua is in place, requiring clangd just
-- runs the file body and registers — no recursive discover() call.
require("loomworks.lsp")
package.loaded["loomworks.integrations.lsp.clangd"] = nil
local clangd = require("loomworks.integrations.lsp.clangd")

--- Drive a sequence of cmd_factory invocations to seed `_j_state` for
--- a root_dir. We can't call the real cmd_factory (it spawns a
--- process); instead we look at the public surface and observe the
--- decisions on_unexpected_exit makes.
local function exit_info(opts)
    return {
        server = "clangd",
        root_dir = opts.root_dir or "/work/A",
        exit_code = opts.exit_code or 0,
        signal = opts.signal or 0,
        attempt = opts.attempt or 1,
        args = opts.args or { "clangd" },
    }
end

describe("clangd on_unexpected_exit", function()
    -- Reload only the clangd module between tests so the per-root
    -- adaptive state resets. lsp.lua stays loaded — nuking it triggers
    -- a discover() loop that re-requires the clangd we're mid-loading.
    before_each(function()
        package.loaded["loomworks.integrations.lsp.clangd"] = nil
        clangd = require("loomworks.integrations.lsp.clangd")
    end)

    describe("with_j argv shape", function()
        --- Regression: previously we emitted "-j" .. tostring(n) as a
        --- single argv element ("-j12"). clangd's cl::opt parser then
        --- rejected it with:
        ---   "for the -j option: may not occur within a group!"
        --- The right shape is two argv elements (-j, N) so the parser
        --- sees the value as a separate token. -j=N would also work
        --- but we use the spaced form to match `clangd --help`.
        it("emits -j and N as two separate argv elements", function()
            local out = clangd._with_j_for_tests({ "clangd" }, 12)
            assert.same({ "clangd", "-j", "12" }, out)
        end)

        it("does not concatenate -j with its value", function()
            local out = clangd._with_j_for_tests({ "clangd" }, 6)
            for _, arg in ipairs(out) do
                assert.is_nil(arg:match("^%-j%d"),
                    "found glued '-jN' argv element: " .. arg
                        .. " — clangd's cl::opt parser rejects this")
            end
        end)

        it("appends -j to the end so it overrides earlier values", function()
            local out = clangd._with_j_for_tests(
                { "clangd", "-j", "24", "--background-index" }, 6)
            -- last -j wins per LLVM cl::opt; the new one must be at
            -- the tail so any preceding user-supplied -j is overridden.
            assert.equals("-j", out[#out - 1])
            assert.equals("6", out[#out])
        end)
    end)

    describe("OOM detection", function()
        it("seeds -j 12 on the first OOM (Linux SIGKILL)", function()
            local d = clangd.on_unexpected_exit(exit_info({ signal = 9 }))
            assert.is_true(d.restart)
            assert.is_truthy(d.reason:find("-j 12"),
                "expected `-j 12` in: " .. d.reason)
        end)

        it("halves -j on subsequent OOMs (12 → 6 → 3 → 1)", function()
            assert.is_truthy(clangd.on_unexpected_exit(exit_info({ signal = 9 })).reason:find("-j 12"))
            assert.is_truthy(clangd.on_unexpected_exit(exit_info({ signal = 9 })).reason:find("-j 6"))
            assert.is_truthy(clangd.on_unexpected_exit(exit_info({ signal = 9 })).reason:find("-j 3"))
            assert.is_truthy(clangd.on_unexpected_exit(exit_info({ signal = 9 })).reason:find("-j 1"))
        end)

        it("gives up when OOM hits at -j 1", function()
            for _ = 1, 5 do
                clangd.on_unexpected_exit(exit_info({ signal = 9 }))
            end
            local d = clangd.on_unexpected_exit(exit_info({ signal = 9 }))
            assert.is_false(d.restart)
            assert.is_truthy(d.reason:find("-j 1"))
        end)

        it("treats Windows STATUS_NO_MEMORY as OOM", function()
            local d = clangd.on_unexpected_exit(exit_info({ exit_code = 0xC0000017 }))
            assert.is_true(d.restart)
            assert.is_truthy(d.reason:find("-j 12"))
        end)

        it("treats Windows access violation as OOM (heuristic)", function()
            local d = clangd.on_unexpected_exit(exit_info({ exit_code = 0xC0000005 }))
            assert.is_true(d.restart)
        end)

        it("treats a plain crash (exit 1, signal 0) as non-OOM", function()
            local d = clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            assert.is_true(d.restart)
            assert.is_truthy(d.reason:lower():find("retry"))
        end)

        it("gives up after a non-OOM crash has been retried once", function()
            clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            local d = clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            assert.is_false(d.restart)
            assert.is_truthy(d.reason:lower():find("crash"))
        end)
    end)

    describe("reset", function()
        it("clears state so non-OOM retry budget refreshes", function()
            -- Burn the single retry.
            clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            local d_giveup = clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            assert.is_false(d_giveup.restart)

            -- Reset and we should be willing to retry again.
            clangd.reset("/work/A")
            local d_after = clangd.on_unexpected_exit(exit_info({ exit_code = 1 }))
            assert.is_true(d_after.restart)
        end)
    end)
end)

-- _needs_restart_for_dir: the pure decision behind the LspAttach reconcile
-- that fixes the startup race (clangd started before the workspace loaded, so
-- its cached cmd lacks --compile-commands-dir).
describe("clangd _needs_restart_for_dir", function()
    local clangd = require("loomworks.integrations.lsp.clangd")
    local DIR = "/w/build/variant_Debug"

    it("false when loomworks has no dir to apply", function()
        assert.is_false(clangd._needs_restart_for_dir({ "clangd" }, nil))
    end)

    it("false when the client wasn't started via loomworks (nil resolved args)", function()
        assert.is_false(clangd._needs_restart_for_dir(nil, DIR))
    end)

    it("true when the desired dir is missing from the resolved cmd", function()
        assert.is_true(clangd._needs_restart_for_dir({ "clangd", "--background-index" }, DIR))
    end)

    it("false when the resolved cmd already has the desired dir", function()
        assert.is_false(clangd._needs_restart_for_dir(
            { "clangd", "--compile-commands-dir=" .. DIR }, DIR))
    end)

    it("true when the resolved cmd points at a different dir (stale)", function()
        assert.is_true(clangd._needs_restart_for_dir(
            { "clangd", "--compile-commands-dir=/w/build/other" }, DIR))
    end)
end)

-- ---------------------------------------------------------------------------
-- A clangd started before the LSP state arrived (gate timeout → stock start,
-- no `--compile-commands-dir`) is restarted once the state delivers a usable
-- database dir (spec/plugin.md §9.8: a client restarts when its resolved
-- database directory differs) — on the FIRST state too, when there is no
-- previous state to compare against. Real Neovim client, in-process fake
-- server (vim.lsp.rpc.start is stubbed), the real lsp_source module patched.
-- ---------------------------------------------------------------------------

describe("clangd on_active_set_changed: client started without the state's dir", function()
    local source = require("loomworks.lsp_source")
    local ROOT, DB, saved, rec, entry, started

    local function fake_server(dispatchers)
        local closing, id = false, 0
        local srv = {}
        function srv.request(method, _, callback)
            id = id + 1
            if method == "initialize" then
                callback(nil, { capabilities = {} })
            elseif method == "shutdown" then
                callback(nil, vim.NIL)
            end
            return true, id
        end
        function srv.notify(method)
            if method == "exit" and not closing then
                closing = true
                vim.schedule(function() dispatchers.on_exit(0, 15) end)
            end
            return true
        end
        function srv.is_closing() return closing end
        function srv.terminate() closing = true end
        return srv
    end

    --- Start a "clangd" client through the real cmd_factory.
    local function start_client()
        local b = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_name(b, ROOT .. "/src/x" .. b .. ".cpp")
        local id = vim.lsp.start({
            name = "clangd",
            cmd = clangd.cmd_factory({ vim.v.progpath }),
            root_dir = ROOT,
        }, { bufnr = b, reuse_client = function() return false end })
        assert.is_truthy(id)
        assert.is_true(vim.wait(2000, function()
            local c = vim.lsp.get_client_by_id(id)
            return c ~= nil and c.initialized == true
        end, 10))
        return vim.lsp.get_client_by_id(id)
    end

    local function has_dir(args, dir)
        for _, a in ipairs(args or {}) do
            if a == "--compile-commands-dir=" .. dir then return true end
        end
        return false
    end

    before_each(function()
        ROOT = vim.fs.normalize(vim.fn.tempname())
        DB = ROOT .. "/build/cc"
        vim.fn.mkdir(DB, "p")
        vim.fn.mkdir(ROOT .. "/src", "p")
        local f = assert(io.open(DB .. "/compile_commands.json", "w"))
        f:write("[]")
        f:close()
        entry = { server = "clangd", root_dir = ROOT, compile_commands_dir = DB,
            db_state = "ready" }
        rec = { project = "App", entries = { entry } }
        started = false
        saved = {
            loaded = source.loaded, projects = source.projects,
            find_by_root = source.find_by_root, options = source.options,
            rpc_start = vim.lsp.rpc.start, enable = vim.lsp.enable,
        }
        source.options = function() return nil end
        vim.lsp.rpc.start = function(_, dispatchers) return fake_server(dispatchers) end
        -- restart_clients re-enables the stock config; record it instead.
        vim.lsp.enable = function(name) if name == "clangd" then started = true end end
    end)

    after_each(function()
        for _, c in ipairs(vim.lsp.get_clients({ name = "clangd" })) do c:stop(true) end
        vim.wait(1000, function() return #vim.lsp.get_clients({ name = "clangd" }) == 0 end, 10)
        source.loaded, source.projects = saved.loaded, saved.projects
        source.find_by_root, source.options = saved.find_by_root, saved.options
        vim.lsp.rpc.start, vim.lsp.enable = saved.rpc_start, saved.enable
        pcall(vim.fn.delete, ROOT, "rf")
    end)

    it("restarts it with the dir when the first state arrives", function()
        -- No LSP state yet: the client starts without --compile-commands-dir.
        source.loaded = function() return false end
        source.projects = function() return {} end
        source.find_by_root = function() return nil, nil end
        local client = start_client()
        assert.is_false(has_dir(clangd.get_resolved_cmd(ROOT), DB))

        -- The state arrives (first load: no previous state) with a usable dir.
        source.loaded = function() return true end
        source.projects = function() return { rec } end
        source.find_by_root = function() return rec, entry end
        clangd.on_active_set_changed()

        assert.is_true(vim.wait(2000, function() return client:is_stopped() end, 10),
            "the dir-less client must be stopped for a restart")
        assert.is_true(vim.wait(1000, function() return started end, 10),
            "clangd must be re-enabled to start with the dir")
    end)

    it("leaves a client already carrying the dir alone", function()
        source.loaded = function() return true end
        source.projects = function() return { rec } end
        source.find_by_root = function() return rec, entry end
        local client = start_client()
        assert.is_true(has_dir(clangd.get_resolved_cmd(ROOT), DB))

        clangd.on_active_set_changed()
        clangd.on_active_set_changed()
        vim.wait(200, function() return client:is_stopped() end, 10)
        assert.is_false(client:is_stopped())
        assert.is_false(started)
    end)

    -- clangd spec §3.1: a running clangd keeps running while its database is
    -- stale or failed, and is not restarted for having been stale.
    it("keeps a running client across stale → failed → fresh with the same dir", function()
        source.loaded = function() return true end
        source.projects = function() return { rec } end
        source.find_by_root = function() return rec, entry end
        local client = start_client()
        clangd.on_active_set_changed()
        entry.db_fresh = false
        clangd.on_active_set_changed()
        clangd.on_owned_database_changed(ROOT)
        entry.db_error = "generation failed"
        clangd.on_active_set_changed()
        entry.db_fresh, entry.db_error = true, nil
        clangd.on_active_set_changed()
        clangd.on_owned_database_changed(ROOT)
        vim.wait(200, function() return client:is_stopped() end, 10)
        assert.is_false(client:is_stopped())
        assert.is_false(started)
    end)

    it("defers a dir change seen while stale until the entry is fresh, then restarts", function()
        source.loaded = function() return true end
        source.projects = function() return { rec } end
        source.find_by_root = function() return rec, entry end
        local client = start_client()
        clangd.on_active_set_changed()
        local DB2 = ROOT .. "/build/cc2"
        vim.fn.mkdir(DB2, "p")
        vim.fn.writefile({ "[]" }, DB2 .. "/compile_commands.json")
        entry.compile_commands_dir, entry.db_fresh = DB2, false
        clangd.on_active_set_changed()
        clangd.on_owned_database_changed(ROOT)
        clangd.reconcile_on_attach(client)
        vim.wait(200, function() return client:is_stopped() end, 10)
        assert.is_false(client:is_stopped(), "no restart onto a stale database")
        assert.is_false(started)
        entry.db_fresh = true
        clangd.on_active_set_changed()
        assert.is_true(vim.wait(2000, function() return client:is_stopped() end, 10),
            "restarted for the new dir once fresh")
        assert.is_true(vim.wait(1000, function() return started end, 10))
    end)
end)
