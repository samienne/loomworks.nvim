-- The editor side of `loomworks.LspConfig/1` (step 5l part C; daemon.md
-- §19.16 "LSP configuration", "Unloaded on disconnect", §19.13, §19.20
-- `LspConfig/1`; integrations.md §9.2, §9.7, §9.8): in `daemon` mode the
-- language servers are configured ONLY from the daemon's state — the
-- observer's per-connection read, waiting (held, no timeout) and
-- unavailable (withheld) with no in-process fallback, the re-evaluation in
-- loomworks.lsp, a lost connection stopping the controlled clients,
-- `set_option` only through the daemon, no editor-side database
-- generation, the views never built from the model and launches refused
-- while the workspace is unloaded.
--
-- Most cases drive a real loaded (shell) workspace with a fake connected
-- observer whose connection answers `get` / `set_option` as the test says;
-- one case runs the observer against a real daemon (the lw of LOOMWORKS_LW).

local observer = require("loomworks.daemon.observer")
local source = require("loomworks.lsp_source")
local lsp = require("loomworks.lsp")
local views = require("loomworks.views")
local events = require("loomworks")
local H = require("tests.daemon_helpers")

local LSP_FEATURE = observer.LSP.feature

describe("the editor's LspConfig/1 client (§19.16 LSP configuration)", function()
    local root, ws
    local handlers = {}
    local function on(ev, fn) events.on(ev, fn); handlers[#handlers + 1] = { ev, fn } end

    before_each(function()
        root = H.shell_workspace({ profile = true })
        -- Record the root as a load does, without attaching a real observer:
        -- each case installs its own (fake) one.
        local real_attach = observer.attach
        observer.attach = function() end
        require("loomworks")._load(root)
        observer.attach = real_attach
        ws = { root = require("loomworks").workspace_root() }
        source._reset_changes()
        lsp._reset_gate()
        lsp._reset_withheld()
    end)
    after_each(function()
        for _, h in ipairs(handlers) do events.off(h[1], h[2]) end
        handlers = {}
        local obs = require("loomworks.daemon.observer")._current
        if obs then views.clear(obs) end
        require("loomworks.daemon.observer")._current, require("loomworks.daemon.observer")._attached_root = nil, nil
        views.daemon_root(nil)
        lsp._reset_gate()
        lsp._reset_withheld()
        lsp._gate_timeout_ms = nil
        require("loomworks").shutdown()
    end)

    --- A connected observer of `ws` over a fake connection: `answer(method,
    --- args)` returns the reply (`result, err`) or nothing — then the test
    --- answers through `calls[i].cb` itself.
    local function fake_obs(answer)
        local calls = {}
        local conn = { closed = false }
        function conn:call(object, iface, v, method, args, cb, env)
            local c = { object = object, iface = iface, v = v, method = method, args = args, cb = cb, env = env }
            calls[#calls + 1] = c
            if answer then
                local r, e = answer(method, args)
                if r ~= nil or e ~= nil then cb(r, e) end
            end
        end
        function conn:close() self.closed = true end
        local obs = setmetatable({
            root = ws.root, state = "connected", mode = "interfaces", conn = conn,
            daemon = { pid = 1 }, seq = 0, _tasks = {}, _order = {}, _owned = {},
            _feat = { [LSP_FEATURE] = "subscribed" }, _why = {},
            opts = { environ = function() return { PATH = "/x" } end, resolve = function() return "lw" end,
                relay = function() return { close = function() end } end },
        }, observer.Observer)
        -- Never spawn a relay from a test: a lost connection only records.
        function obs:_spawn() end
        require("loomworks.daemon.observer")._current = obs
        require("loomworks.daemon.observer")._attached_root = "/w"
        -- (What attach does: no view is built in-process, step 6b-alpha.)
        views.daemon_root(ws.root)
        return obs, calls
    end

    --- A daemon state (`get`'s answer): one entry of server `server` for the
    --- `app` project.
    local function dstate(o)
        o = o or {}
        local entry = vim.tbl_extend("force", {
            server = o.server or "clangd", root_dir = ws.root .. "/app", db_state = "ready",
            db_dir = ws.root .. "/out/Debug", db_rev = 0,
        }, o.entry or {})
        return {
            state = o.state or "loaded",
            ready = o.ready ~= false,
            projects = o.projects or { { project = "app", id = "p1", path = "app", entries = { entry } } },
            options = o.options or { clangd = { clang_tidy = true } },
        }
    end

    --- The daemon's project index (as its ProjectsIndex/1 view would hold it:
    --- the daemon's root is a real path, like the editor model's).
    local function daemon_index(obs)
        views.set(obs, "projects", { projects = {
            { key = "app", id = "p1", label = "app", type = "shell", path = "app", abs_path = ws.root .. "/app" },
        } })
    end

    local function wait_phase(phase)
        assert.is_true(vim.wait(3000, function() return (source.daemon_phase()) == phase end, 10),
            "phase " .. tostring((source.daemon_phase())) .. ", want " .. phase)
    end

    local function signal(obs, seq)
        obs:_on_message({ kind = "signal", object = "/lsp", iface = "loomworks.LspConfig", v = 1,
            name = "changed", seq = seq, args = {} })
    end

    describe("reads and the source", function()
        it("in use: the daemon's state only, read with the editor's environment", function()
            local obs, calls = fake_obs(function(m) if m == "get" then return dstate() end end)
            assert.equals("daemon", source.mode())
            obs:_fetch_lsp()
            wait_phase("loaded")
            assert.equals("/lsp", calls[1].object)
            assert.equals("loomworks.LspConfig", calls[1].iface)
            assert.equals("get", calls[1].method)
            assert.same({ PATH = "/x" }, calls[1].env)
            assert.is_true(source.in_use())
            assert.equals("p1", source.projects()[1].id)
            assert.equals("p1", source.state().projects[1].id)
            assert.is_true(source.loaded())
            assert.is_true(source.loaded_and_ready())
            assert.is_false(source.waiting())
            assert.same({ clang_tidy = true }, source.options("clangd"))
        end)

        it("the buffer's project is lw.buf_project's record (§19.13), by key only", function()
            local obs = fake_obs(function(m) if m == "get" then return dstate() end end)
            obs:_fetch_lsp()
            wait_phase("loaded")
            -- No daemon project index yet: no buffer maps (never the model's).
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/src/main.cpp")
            assert.is_nil(source.project_for_buf(buf))
            daemon_index(obs)
            assert.equals("app", source.project_for_buf(buf).project)
            assert.equals("p1", source.project_for_buf(buf).id)
            -- Separator-bounded: a sibling directory sharing the prefix is not in it.
            local other = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(other, root .. "/appendix/x.cpp")
            assert.is_nil(source.project_for_buf(other))
            vim.api.nvim_buf_delete(buf, { force = true })
            vim.api.nvim_buf_delete(other, { force = true })
        end)

        it("a buffer spelled through a link maps by its physical identity (Windows 8.3, junctions)", function()
            local real = ws.root .. "/real"
            vim.fn.mkdir(real .. "/src", "p")
            local link = H.tmp() .. "/via"
            assert(vim.uv.fs_symlink(real, link, { dir = true, junction = true }))
            local index = { projects = { { key = "app", abs_path = vim.uv.fs_realpath(real) } } }
            assert.equals("app", views.match(index, link .. "/src/x.cpp").key)
            assert.is_true(views.under(ws.root, link .. "/src/x.cpp"))
            assert.is_false(views.under(ws.root .. "/rea", link .. "/src/x.cpp"))
            assert.is_nil(views.match(index, H.tmp() .. "/elsewhere/x.cpp"))
        end)

        it("a linked spelling inside an outer project maps to the inner project it really lies in", function()
            -- Projects `ws` and `ws/longdirname`; the buffer is spelled through
            -- a link inside `ws` that resolves into `longdirname` (as a Windows
            -- 8.3 `LONGDI~1` does): its spelling matches the outer project,
            -- its physical identity the inner one — the inner one wins.
            local inner = ws.root .. "/longdirname"
            vim.fn.mkdir(inner, "p")
            local link = ws.root .. "/via"
            assert(vim.uv.fs_symlink(inner, link, { dir = true, junction = true }))
            local index = { projects = {
                { key = "outer", abs_path = vim.uv.fs_realpath(ws.root) },
                { key = "inner", abs_path = vim.uv.fs_realpath(inner) },
            } }
            assert.equals("inner", views.match(index, link .. "/x.c").key)
            assert.equals("outer", views.match(index, ws.root .. "/other/x.c").key)
            -- A real 8.3 short name, where the volume generates them.
            if vim.fn.has("win32") == 1 then
                local out = vim.fn.system({ "cmd", "/c", "for %I in (\"" .. inner:gsub("/", "\\") .. "\") do @echo %~sI" })
                local short = vim.trim(out or ""):gsub("\\", "/")
                if vim.v.shell_error == 0 and short:find("~", 1, true) then
                    assert.equals("inner", views.match(index, short .. "/x.c").key)
                end
            end
        end)

        it("a project root spelled through a link matches a buffer opened by its real path", function()
            local real = ws.root .. "/realroot"
            vim.fn.mkdir(real .. "/src", "p")
            local link = H.tmp() .. "/rootlink"
            assert(vim.uv.fs_symlink(real, link, { dir = true, junction = true }))
            local index = { projects = { { key = "app", abs_path = link } } }
            local file = vim.uv.fs_realpath(real) .. "/src/x.cpp"
            assert.equals("app", views.match(index, file).key)
            assert.is_true(views.under(link, file))
            assert.is_false(views.under(H.tmp() .. "/rootlin", file))
            assert.is_nil(views.match(index, ws.root .. "/elsewhere/x.cpp"))
        end)

        it("a link inside a project pointing outside it maps by its spelling", function()
            -- ws/vendor -> <tmp>/outside: the buffer's physical path is under
            -- no project, its spelling is under `ws`.
            local outside = H.tmp() .. "/outside"
            vim.fn.mkdir(outside, "p")
            local link = ws.root .. "/vendor"
            assert(vim.uv.fs_symlink(outside, link, { dir = true, junction = true }))
            local index = { projects = { { key = "app", abs_path = ws.root } } }
            assert.equals("app", views.match(index, link .. "/lib/x.c").key)
            assert.is_true(views.under(ws.root, link .. "/lib/x.c"))
            -- The outside folder spelled as itself is not in the project.
            assert.is_nil(views.match(index, outside .. "/lib/x.c"))
            assert.is_false(views.under(ws.root, outside .. "/lib/x.c"))
            -- Still separator-bounded on the spelling.
            assert.is_false(views.under(ws.root .. "/vend", link .. "/lib/x.c"))
        end)

        it("a junction nested in a project into a shorter physical path maps to the junction's project", function()
            -- A at C:/proj/ws; B at C:/proj/ws/ext, a junction to D:/e. The
            -- buffer C:/proj/ws/ext/f.c is physically D:/e/f.c: under B's
            -- physical root (shorter than A's) and under A only by spelling.
            -- Physical containment wins, so both spellings map to B.
            local saved = views._fs_realpath
            local owner = {}
            views._fs_realpath = function(p)
                p = p:gsub("\\", "/")
                local rest = p:match("^[Cc]:/proj/ws/ext(.*)$")
                if rest and (rest == "" or rest:sub(1, 1) == "/") then return "D:\\e" .. rest end
                if p:match("^[Cc]:/proj/ws$") or p:match("^[Cc]:/proj/ws/") then return p end
                if p:match("^[Dd]:/e$") or p:match("^[Dd]:/e/") then return p end
                return nil
            end
            local ok, err = pcall(function()
                local index = { projects = {
                    { key = "a", abs_path = "C:/proj/ws" },
                    { key = "b", abs_path = "C:/proj/ws/ext" },
                } }
                views.set(owner, "projects", index) -- forget cached identities
                assert.equals("b", views.match(index, "C:/proj/ws/ext/f.c").key)
                assert.equals("b", views.match(index, "D:/e/f.c").key)
                assert.equals("a", views.match(index, "C:/proj/ws/f.c").key)
            end)
            views._fs_realpath = saved
            views.clear(owner)
            assert(ok, err)
        end)

        it("an unreachable UNC path never resolves above its share", function()
            local saved = views._fs_realpath
            -- Nothing on the share resolves; `/` would resolve to the drive root.
            views._fs_realpath = function(p)
                if p == "/" then return "C:\\" end
                if p:sub(1, 2) == "//" then return nil end
                return saved(p)
            end
            local ok, err = pcall(function()
                local file = "//srvunc/share/x/y.c"
                assert.is_false(views.under("C:/srvunc/share/x", file))
                assert.is_nil(views.match({ projects = { { key = "c", abs_path = "C:/srvunc/share" } } }, file))
                -- Its own spelling still matches a root on the share.
                assert.is_true(views.under("//srvunc/share/x", file))
            end)
            views._fs_realpath = saved
            assert(ok, err)
        end)

        it("a retargeted link is re-resolved once the ProjectsIndex view changes", function()
            local a, b = ws.root .. "/pa", ws.root .. "/pb"
            vim.fn.mkdir(a, "p"); vim.fn.mkdir(b, "p")
            local link = H.tmp() .. "/retarget"
            assert(vim.uv.fs_symlink(a, link, { dir = true, junction = true }))
            local index = { projects = {
                { key = "a", abs_path = vim.uv.fs_realpath(a) },
                { key = "b", abs_path = vim.uv.fs_realpath(b) },
            } }
            assert.equals("a", views.match(index, link .. "/x.c").key)
            assert(vim.uv.fs_unlink(link) or vim.uv.fs_rmdir(link))
            assert(vim.uv.fs_symlink(b, link, { dir = true, junction = true }))
            -- Cached until the index view changes.
            assert.equals("a", views.match(index, link .. "/x.c").key)
            local owner = {}
            views.set(owner, "projects", index)
            assert.equals("b", views.match(index, link .. "/x.c").key)
            views.clear(owner)
        end)

        it("waits while connecting and while unloaded, with no in-process state", function()
            local obs, calls = fake_obs()
            -- No connection yet: waiting.
            obs.state = "connecting"
            local phase, d = source.daemon_phase()
            assert.equals("waiting", phase)
            assert.equals("connecting", d.why)
            assert.is_true(source.waiting())
            assert.is_false(source.loaded())
            assert.is_false(source.loaded_and_ready())
            assert.is_true(source.pending())
            assert.same({}, source.projects())
            assert.equals("unloaded", source.state().state)
            assert.is_nil(source.options("clangd"))
            -- The first read in flight: still waiting.
            obs.state = "connected"
            obs:_fetch_lsp()
            assert.equals("waiting", (source.daemon_phase()))
            calls[1].cb(dstate({ state = "unloaded", ready = false, projects = {}, options = {} }))
            assert.is_true(vim.wait(2000, function() return obs._lsp_read ~= nil end, 10))
            phase, d = source.daemon_phase()
            assert.equals("waiting", phase)
            assert.equals("unloaded", d.why)
            assert.same({}, source.projects())
            local note, warn = obs:lsp_note()
            assert.equals("lsp configuration: waiting for the workspace daemon — language servers held", note)
            assert.is_false(warn)
            signal(obs, 1)
            calls[2].cb(dstate())
            wait_phase("loaded")
            assert.is_true(source.in_use())
            assert.is_nil((obs:lsp_note()))
        end)

        it("loaded but not ready is pending", function()
            local obs = fake_obs(function(m) if m == "get" then return dstate({ ready = false }) end end)
            obs:_fetch_lsp()
            wait_phase("loaded")
            assert.is_false(source.waiting())
            assert.is_true(source.pending())
            assert.is_false(source.loaded_and_ready())
        end)

        it("a declined or failed read, or a refused/error state, is unavailable until the next change", function()
            local reply = { nil, { code = "internal", message = "boom" } }
            local obs, calls = fake_obs(function(m) if m == "get" then return reply[1], reply[2] end end)
            obs:_fetch_lsp()
            wait_phase("unavailable")
            local _, d = source.daemon_phase()
            assert.equals("daemon", d.kind)
            assert.truthy(d.note:find("LspConfig/1.get failed: boom", 1, true))
            assert.is_false(source.in_use())
            assert.same({}, source.projects())
            assert.is_nil(obs._degraded) -- not a missing method
            local note, warn = obs:lsp_note()
            assert.truthy(note:find("— language servers withheld", 1, true))
            assert.is_true(warn)
            -- A `Workspace/1` `changed` reads again.
            reply = { { outcome = "declined", reason = "stopping" } }
            obs:_model_change(1, obs.generation)
            assert.is_true(vim.wait(3000, function()
                return #calls == 2 and select(2, source.daemon_phase()).note == "LspConfig/1.get declined (stopping)"
            end, 10))
            reply = { dstate({ state = "refused", ready = false, projects = {}, options = {} }) }
            obs:_model_change(2, obs.generation)
            assert.is_true(vim.wait(3000, function()
                return #calls == 3 and select(2, source.daemon_phase()).kind == "error"
            end, 10))
            reply = { dstate() }
            obs:_model_change(3, obs.generation)
            wait_phase("loaded")
        end)

        it("not carried: no binary, protocol 10, a missing method or another version is unavailable", function()
            local obs = fake_obs(function(m) if m == "get" then return nil, { code = "unknown_method", message = "get" } end end)
            obs:_fetch_lsp()
            wait_phase("unavailable")
            assert.is_true(obs._degraded.get)
            assert.is_false(obs:can_call("get"))
            assert.truthy(select(2, source.daemon_phase()).note:find("LspConfig/1.get", 1, true))
            -- Never noted as running in-process.
            assert.is_nil(obs._method_notes)
            -- Offered at another version only.
            obs._degraded = nil
            obs._lsp_read = nil
            obs._feat[LSP_FEATURE] = "missing"
            obs._why[LSP_FEATURE] = "lsp configuration: daemon offers loomworks.LspConfig/2, editor needs /1"
            local phase, d = source.daemon_phase()
            assert.equals("unavailable", phase)
            assert.equals("daemon offers loomworks.LspConfig/2, editor needs /1", d.note)
            assert.is_false(obs:can_call("set_option"))
            -- The describe not answered yet (nothing settled): waiting.
            obs._feat[LSP_FEATURE], obs._why[LSP_FEATURE] = nil, nil
            assert.equals("waiting", (source.daemon_phase()))
            -- No host binary.
            obs.mode, obs.state = "interfaces", "no-binary"
            phase, d = source.daemon_phase()
            assert.equals("unavailable", phase)
            assert.equals("no lw host binary", d.note)
        end)

        it("a lost connection unloads the workspace until the daemon reports loaded", function()
            local obs = fake_obs(function(m) if m == "get" then return dstate() end end)
            require("loomworks.daemon.observer")._attached_root = "/w"
            obs:_fetch_lsp()
            wait_phase("loaded")
            local seen = 0
            on("daemon_lsp_config", function() seen = seen + 1 end)
            obs:_on_closed(obs.conn)
            local phase, d = source.daemon_phase()
            assert.equals("waiting", phase)
            assert.equals("disconnected", d.why)
            assert.is_false(source.in_use())
            assert.is_nil(obs._lsp_read)
            assert.is_true(seen >= 1)
            local text, warn = observer.runtime_line(ws)
            assert.truthy(text:find(observer.LOST_NOTE, 1, true), text)
            assert.truthy(text:find("language servers stopped, held", 1, true), text)
            assert.is_true(warn)
            -- Reconnected, the daemon not loaded yet: still unloaded.
            local conn2 = { closed = false }
            local n = 0
            function conn2:call(_, _, _, method, _, cb)
                n = n + 1
                if method == "get" then cb(n == 1 and dstate({ state = "unloaded", ready = false, projects = {} }) or dstate()) end
            end
            obs.conn, obs.state, obs.mode = conn2, "connected", "interfaces"
            obs._feat, obs._why = { [LSP_FEATURE] = "subscribed" }, {}
            obs:_fetch_lsp()
            assert.equals("disconnected", select(2, source.daemon_phase()).why)
            assert.is_true((obs:workspace_unloaded()))
            text = observer.runtime_line(ws)
            assert.truthy(text:find(observer.LOST_NOTE, 1, true), text)
            obs:_fetch_lsp()
            wait_phase("loaded")
            assert.is_nil(obs._lost)
            assert.is_false((obs:workspace_unloaded()))
            assert.is_nil(observer.runtime_line(ws):find(observer.LOST_NOTE, 1, true))
        end)

        it("ignores a get reply from before /lsp was removed and re-added", function()
            local obs, calls = fake_obs()
            obs:_fetch_lsp()
            assert.equals(1, #calls)
            obs:_on_objects_changed({ removed = { "/lsp" } })
            assert.is_nil(obs._lsp_fetch)
            -- Re-added and subscribed again: a new read.
            obs._feat[LSP_FEATURE] = "subscribed"
            obs:_fetch_lsp()
            local second = calls[#calls]
            assert.equals("get", second.method)
            -- The old reply arrives late: ignored.
            calls[1].cb(dstate({ entry = { db_state = "unconfigured" } }))
            assert.is_nil(obs._lsp_read)
            assert.is_not_nil(obs._lsp_fetch)
            second.cb(dstate())
            wait_phase("loaded")
            assert.equals("ready", source.projects()[1].entries[1].db_state)
        end)
    end)

    describe("re-evaluation in loomworks.lsp (§9.7, §9.8)", function()
        local hits
        before_each(function()
            hits = { active = 0, options = {}, db = {} }
            lsp.register("fakesrv", {
                on_active_set_changed = function() hits.active = hits.active + 1 end,
                on_lsp_options_changed = function(p) hits.options[#hits.options + 1] = p end,
                on_owned_database_changed = function(dir) hits.db[#hits.db + 1] = dir end,
                withhold_reason = function(entry)
                    if entry.db_state == "unconfigured" then return "unconfigured" end
                    return nil
                end,
            })
        end)
        after_each(function() lsp.register("fakesrv", {}) end)

        local function held_buf(name)
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, name or (root .. "/app/main.cpp"))
            local started = {}
            lsp.managed_root_dir("fakesrv", buf, function(dir) started[#started + 1] = dir end)
            return buf, started
        end

        it("a switch, changed entries, options and a raised db_rev each reach the integrations", function()
            local st = dstate({ server = "fakesrv", options = { fakesrv = { a = 1 } } })
            local obs = fake_obs(function(m) if m == "get" then return vim.deepcopy(st) end end)
            obs:_fetch_lsp()
            wait_phase("loaded")
            -- The switch to the daemon's state: an active-set change; no
            -- option change on the first state in use.
            assert.is_true(vim.wait(2000, function() return hits.active == 1 end, 10))
            vim.wait(50)
            assert.equals(0, #hits.options)
            -- A database the daemon wrote (db_rev raised): the completion signal.
            st.projects[1].entries[1].db_rev = 1
            obs:_fetch_lsp()
            assert.is_true(vim.wait(2000, function() return #hits.db == 1 end, 10))
            assert.equals(ws.root .. "/app", hits.db[1])
            assert.equals(1, hits.active)
            -- An option the daemon reports changed.
            st.options.fakesrv.a = 2
            obs:_fetch_lsp()
            assert.is_true(vim.wait(2000, function() return #hits.options == 1 end, 10))
            assert.same({ server = "fakesrv", key = "a", value = 2 }, hits.options[1])
            -- Changed entries.
            st.projects[1].entries[1].db_state = "unconfigured"
            obs:_fetch_lsp()
            assert.is_true(vim.wait(2000, function() return hits.active == 2 end, 10))
            -- An unchanged read changes nothing.
            obs:_fetch_lsp()
            vim.wait(100)
            assert.equals(2, hits.active)
            assert.equals(1, #hits.options)
            assert.equals(1, #hits.db)
        end)

        it("the hold is released on the daemon's ready", function()
            local obs, calls = fake_obs()
            daemon_index(obs)
            obs:_fetch_lsp()
            local buf, started = held_buf()
            assert.equals(1, lsp._gate_queue_len())
            assert.equals("held", lsp.buf_state(buf))
            -- Loaded, not ready: still held.
            calls[1].cb(dstate({ server = "fakesrv", ready = false }))
            wait_phase("loaded")
            assert.equals(1, lsp._gate_queue_len())
            obs:_fetch_lsp()
            calls[2].cb(dstate({ server = "fakesrv" }))
            assert.is_true(vim.wait(2000, function() return #started == 1 end, 10))
            assert.equals(0, lsp._gate_queue_len())
            assert.equals("ok", lsp.buf_state(buf))
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        it("a clangd not yet running is held while its database is stale or failed, and attaches once fresh (db_fresh / db_error)", function()
            local clangd = require("loomworks.integrations.lsp.clangd")
            lsp.register("fakeclangd", { withhold_reason = clangd.withhold_reason })
            local db = vim.fs.normalize(vim.fn.tempname())
            vim.fn.mkdir(db, "p")
            vim.fn.writefile({ "[]" }, db .. "/compile_commands.json")
            local retriggered = {}
            local saved_retrigger = lsp._retrigger_attach
            lsp._retrigger_attach = function(b, servers)
                for s in pairs(servers) do retriggered[#retriggered + 1] = { b, s } end
            end
            local st = dstate({ server = "fakeclangd", entry = { compile_commands_dir = db, db_fresh = false } })
            local obs = fake_obs(function(m) if m == "get" then return vim.deepcopy(st) end end)
            daemon_index(obs)
            obs:_fetch_lsp()
            wait_phase("loaded")
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/main.cpp")
            local started = {}
            lsp.managed_root_dir("fakeclangd", buf, function(dir) started[#started + 1] = dir end)
            assert.is_true(vim.wait(2000, function() return lsp.buf_state(buf) == "withheld_db_stale" end, 10),
                "state " .. lsp.buf_state(buf))
            assert.equals(0, #started)
            -- Its regeneration failed: still withheld, now naming the failure;
            -- no safety-timeout fallback.
            lsp._gate_timeout_ms = 30
            st.projects[1].entries[1].db_error = "generation failed"
            obs:_fetch_lsp()
            assert.is_true(vim.wait(2000, function() return lsp.buf_state(buf) == "withheld_db_failed" end, 10),
                "state " .. lsp.buf_state(buf))
            vim.wait(100)
            assert.equals("withheld_db_failed", lsp.buf_state(buf))
            assert.equals(0, #started + #retriggered)
            -- Fresh with no error: the buffer's clangd attach is re-run.
            st.projects[1].entries[1].db_fresh = true
            st.projects[1].entries[1].db_error = nil
            obs:_fetch_lsp()
            assert.is_true(vim.wait(2000, function() return #retriggered == 1 end, 10))
            assert.same({ buf, "fakeclangd" }, retriggered[1])
            assert.equals("ok", lsp.buf_state(buf))
            lsp._retrigger_attach = saved_retrigger
            lsp.register("fakeclangd", {})
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        it("a running clangd keeps running across stale → failed → fresh; new buffers join it; status names the reason", function()
            local clangd = require("loomworks.integrations.lsp.clangd")
            lsp.register("fakeclangd", { withhold_reason = clangd.withhold_reason })
            local db = vim.fs.normalize(vim.fn.tempname())
            vim.fn.mkdir(db, "p")
            vim.fn.writefile({ "[]" }, db .. "/compile_commands.json")
            local st = dstate({ server = "fakeclangd", entry = { compile_commands_dir = db, db_fresh = true } })
            local obs = fake_obs(function(m) if m == "get" then return vim.deepcopy(st) end end)
            daemon_index(obs)
            obs:_fetch_lsp()
            wait_phase("loaded")
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/main.cpp")
            lsp.managed_root_dir("fakeclangd", buf, function() end)
            assert.equals("ok", lsp.buf_state(buf))
            local stopped, detached = 0, 0
            local client = { id = 4545, name = "fakeclangd", root_dir = ws.root .. "/app",
                attached_buffers = { [buf] = true } }
            function client:stop() stopped = stopped + 1 end
            function client:is_stopped() return stopped > 0 end
            local orig_get, orig_mark, orig_detach, orig_retrigger =
                vim.lsp.get_clients, lsp.mark_managed_stop, vim.lsp.buf_detach_client, lsp._retrigger_attach
            local managed, retriggered = {}, {}
            vim.lsp.get_clients = function(f)
                if f and f.name == "fakeclangd" then return { client } end
                return {}
            end
            lsp.mark_managed_stop = function(id) managed[#managed + 1] = id end
            vim.lsp.buf_detach_client = function() detached = detached + 1 end
            lsp._retrigger_attach = function(b, servers)
                for s in pairs(servers) do retriggered[#retriggered + 1] = { b, s } end
            end
            local other = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(other, root .. "/app/other.cpp")
            local ok, err = pcall(function()
                -- A reconfigure makes the database stale: kept, status says so.
                st.projects[1].entries[1].db_fresh = false
                obs:_fetch_lsp()
                assert.is_true(vim.wait(2000, function() return lsp.buf_state(buf) == "withheld_db_stale" end, 10),
                    "state " .. lsp.buf_state(buf))
                -- A new buffer of the project attaches to the running client.
                local started = {}
                lsp.managed_root_dir("fakeclangd", other, function(dir) started[#started + 1] = dir end)
                assert.same({ vim.fs.normalize(ws.root .. "/app") }, vim.tbl_map(vim.fs.normalize, started))
                assert.equals("withheld_db_stale", lsp.buf_state(other))
                -- Its regeneration fails: still running, status names it.
                st.projects[1].entries[1].db_error = "generation failed"
                obs:_fetch_lsp()
                assert.is_true(vim.wait(2000, function() return lsp.buf_state(buf) == "withheld_db_failed" end, 10),
                    "state " .. lsp.buf_state(buf))
                -- Fresh again: status ok, the client neither stopped nor re-attached.
                st.projects[1].entries[1].db_fresh = true
                st.projects[1].entries[1].db_error = nil
                obs:_fetch_lsp()
                assert.is_true(vim.wait(2000, function() return lsp.buf_state(buf) == "ok" end, 10),
                    "state " .. lsp.buf_state(buf))
                vim.wait(50)
                assert.equals(0, stopped)
                assert.equals(0, detached)
                assert.same({}, managed)
                assert.same({}, retriggered)
            end)
            vim.lsp.get_clients, lsp.mark_managed_stop, vim.lsp.buf_detach_client, lsp._retrigger_attach =
                orig_get, orig_mark, orig_detach, orig_retrigger
            lsp.register("fakeclangd", {})
            vim.api.nvim_buf_delete(other, { force = true })
            vim.api.nvim_buf_delete(buf, { force = true })
            assert(ok, err)
        end)

        it("waiting for the daemon holds with no timeout and never resolves in-process", function()
            local obs = fake_obs()
            obs.state = "connecting"
            lsp._gate_timeout_ms = 30
            local buf, started = held_buf()
            assert.equals(1, lsp._gate_queue_len())
            vim.wait(200)
            assert.equals(1, lsp._gate_queue_len())
            assert.equals("held", lsp.buf_state(buf))
            assert.equals(0, #started)
            assert.equals("waiting", (source.daemon_phase()))
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        it("the safety timeout of a loaded-but-not-ready hold resolves against the daemon's state", function()
            local obs = fake_obs(function(m)
                if m == "get" then return dstate({ server = "fakesrv", ready = false, entry = { db_state = "unconfigured" } }) end
            end)
            daemon_index(obs)
            lsp._gate_timeout_ms = 30
            obs:_fetch_lsp()
            wait_phase("loaded")
            local buf, started = held_buf()
            assert.equals(1, lsp._gate_queue_len())
            assert.is_true(vim.wait(2000, function() return lsp._gate_queue_len() == 0 end, 10))
            assert.equals("withheld_unconfigured", lsp.buf_state(buf))
            assert.equals(0, #started)
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        it("unavailable withholds: withheld_daemon, or withheld_error for a failed load", function()
            local obs = fake_obs()
            obs.state = "no-binary"
            local buf, started = held_buf()
            assert.equals(0, lsp._gate_queue_len())
            assert.equals("withheld_daemon", lsp.buf_state(buf))
            assert.equals(0, #started)
            -- A buffer outside the root takes the stock path.
            local out = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(out, H.tmp() .. "/x.cpp")
            local fell = 0
            lsp.managed_root_dir("fakesrv", out, function() end, function() fell = fell + 1 end)
            assert.equals("none", lsp.buf_state(out))
            assert.equals(1, fell)
            -- The daemon's load failed.
            obs.state = "connected"
            obs._lsp_read = { state = dstate({ state = "error", ready = false, projects = {} }) }
            lsp._reevaluate_now()
            assert.equals("withheld_error", lsp.buf_state(buf))
            vim.api.nvim_buf_delete(buf, { force = true })
            vim.api.nvim_buf_delete(out, { force = true })
        end)

        it("a held buffer is released, withheld_error, when the daemon's load fails", function()
            local obs, calls = fake_obs()
            obs:_fetch_lsp()
            local buf, started = held_buf()
            assert.equals(1, lsp._gate_queue_len())
            assert.equals("held", lsp.buf_state(buf))
            calls[1].cb(dstate({ state = "error", ready = false, projects = {} }))
            assert.is_true(vim.wait(2000, function() return lsp._gate_queue_len() == 0 end, 10))
            assert.equals("withheld_error", lsp.buf_state(buf))
            assert.equals(0, #started)
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        describe("a buffer of another workspace (§9.7, §13.3)", function()
            local other, saved_input, saved_cwd, answer
            before_each(function()
                -- A second workspace on disk (its marker only), opened while
                -- `ws` is loaded and ready: a cwd / session switch.
                other = (vim.uv.fs_realpath(H.tmp()) or ""):gsub("\\", "/")
                vim.fn.mkdir(other .. "/app", "p")
                vim.fn.mkdir(other .. "/.lw", "p")
                local f = io.open(other .. "/.lw/user.json", "w"); f:write("{}"); f:close()
                -- Loaded before the cases chdir away (the runner's rtp may be
                -- relative to the cwd).
                require("loomworks.auto_load")
                require("loomworks.root_finder")
                saved_input, saved_cwd = vim.ui.input, vim.fn.getcwd()
                answer = nil
                vim.ui.input = function(_, cb) answer = cb end
            end)
            after_each(function()
                vim.ui.input = saved_input
                vim.fn.chdir(saved_cwd)
                require("loomworks.auto_load")._prompting = {}
            end)

            local function loaded_ready()
                local obs = fake_obs(function(m) if m == "get" then return dstate({ server = "fakesrv" }) end end)
                daemon_index(obs)
                obs:_fetch_lsp()
                wait_phase("loaded")
                assert.is_true(source.loaded_and_ready())
                return obs
            end

            local function other_buf()
                local buf = vim.api.nvim_create_buf(true, false)
                vim.api.nvim_buf_set_name(buf, other .. "/app/main.cpp")
                local started, fell = {}, { n = 0 }
                lsp.managed_root_dir("fakesrv", buf, function(dir) started[#started + 1] = dir end,
                    function() fell.n = fell.n + 1 end)
                return buf, started, fell
            end

            it("is held while the switch prompt is open, never decided against the loaded one; a decline falls back", function()
                loaded_ready()
                lsp._gate_timeout_ms = 30
                vim.fn.chdir(other)
                require("loomworks.auto_load").check_cwd()
                assert.is_function(answer, "the switch prompt opened")
                local buf, started, fell = other_buf()
                assert.equals(1, lsp._gate_queue_len())
                assert.equals("held", lsp.buf_state(buf))
                -- The safety timeout does not end a hold an open prompt keeps.
                vim.wait(200)
                assert.equals(1, lsp._gate_queue_len())
                assert.equals(0, #started)
                assert.equals(0, fell.n)
                answer("n")
                assert.is_true(vim.wait(2000, function() return fell.n == 1 end, 10))
                assert.equals(0, lsp._gate_queue_len())
                assert.equals("none", lsp.buf_state(buf))
                assert.equals(0, #started)
                vim.api.nvim_buf_delete(buf, { force = true })
            end)

            it("an accepted switch resolves it against the new workspace once that one is ready", function()
                loaded_ready()
                lsp._gate_timeout_ms = 30
                vim.fn.chdir(other)
                local lw = require("loomworks")
                local real_setup, set_up, obs2 = lw.setup, nil, nil
                -- The load attaches an observer of the new workspace, still
                -- connecting (as `load` does).
                lw.setup = function(o)
                    set_up = o
                    ws.root = other
                    obs2 = fake_obs(function(m) if m == "get" then return dstate({ server = "fakesrv" }) end end)
                    obs2.state = "connecting"
                end
                require("loomworks.auto_load").check_cwd()
                local buf, started, fell = other_buf()
                -- The user answers after the safety timeout.
                vim.wait(200)
                assert.equals(1, lsp._gate_queue_len())
                answer("y")
                lw.setup = real_setup
                assert.same({ root = other }, set_up)
                -- Past the safety timeout: still held for the new workspace.
                vim.wait(200)
                assert.equals("held", lsp.buf_state(buf))
                assert.equals(0, #started)
                assert.equals(0, fell.n)
                -- The new workspace's daemon reports loaded and ready.
                obs2.state = "connected"
                daemon_index(obs2)
                obs2:_fetch_lsp()
                wait_phase("loaded")
                assert.is_true(vim.wait(2000, function() return #started == 1 end, 10))
                assert.equals(other .. "/app", started[1])
                assert.equals("ok", lsp.buf_state(buf))
                assert.equals(0, fell.n)
                vim.api.nvim_buf_delete(buf, { force = true })
            end)

            it("with no prompt (a workspace auto-load never loads) is held, then the safety timeout falls back", function()
                local obs = loaded_ready()
                lsp._gate_timeout_ms = 100
                local buf, started, fell = other_buf()
                assert.equals(1, lsp._gate_queue_len())
                assert.equals("held", lsp.buf_state(buf))
                -- The loaded workspace's own changes do not release it.
                obs:_fetch_lsp()
                vim.wait(20)
                assert.equals(1, lsp._gate_queue_len())
                assert.is_true(vim.wait(2000, function() return fell.n == 1 end, 10))
                assert.equals(0, lsp._gate_queue_len())
                assert.equals("none", lsp.buf_state(buf))
                assert.equals(0, #started)
                vim.api.nvim_buf_delete(buf, { force = true })
            end)
        end)

        it("a lost connection stops the controlled clients (managed stop) and holds their buffers", function()
            local obs = fake_obs(function(m) if m == "get" then return dstate({ server = "fakesrv" }) end end)
            daemon_index(obs)
            obs:_fetch_lsp()
            wait_phase("loaded")
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/main.cpp")
            local stopped = 0
            local client = { id = 4242, root_dir = ws.root .. "/app", attached_buffers = { [buf] = true } }
            function client:stop() stopped = stopped + 1 end
            local orig_get, orig_mark, orig_retrigger = vim.lsp.get_clients, lsp.mark_managed_stop, lsp._retrigger_attach
            local managed, retriggered = {}, {}
            vim.lsp.get_clients = function(f)
                if f and f.name == "fakesrv" and stopped == 0 then return { client } end
                return {}
            end
            lsp.mark_managed_stop = function(id) managed[#managed + 1] = id end
            lsp._retrigger_attach = function(b, servers) retriggered[#retriggered + 1] = { b, servers } end
            local ok, err = pcall(function()
                obs:_on_closed(obs.conn)
                assert.is_true(vim.wait(2000, function() return stopped == 1 end, 10))
                assert.same({ 4242 }, managed)
                assert.equals("held", lsp.buf_state(buf))
                -- The daemon reports loaded again after a reconnect: started.
                local conn2 = { closed = false }
                function conn2:call(_, _, _, method, _, cb)
                    if method == "get" then cb(dstate({ server = "fakesrv" })) end
                end
                obs.conn, obs.state, obs.mode = conn2, "connected", "interfaces"
                obs._feat, obs._why = { [LSP_FEATURE] = "subscribed" }, {}
                obs:_fetch_lsp()
                assert.is_true(vim.wait(2000, function() return #retriggered == 1 end, 10))
                assert.equals(buf, retriggered[1][1])
            end)
            vim.lsp.get_clients, lsp.mark_managed_stop, lsp._retrigger_attach = orig_get, orig_mark, orig_retrigger
            vim.api.nvim_buf_delete(buf, { force = true })
            assert(ok, err)
        end)

        -- §19.16 "Running clients": waiting while connected, or an
        -- unavailable configuration, starts no client and stops none; the
        -- buffers of a running client keep status `ok`.
        local function running_client_case(make_not_loaded)
            local obs = fake_obs(function(m) if m == "get" then return dstate({ server = "fakesrv" }) end end)
            daemon_index(obs)
            obs:_fetch_lsp()
            wait_phase("loaded")
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/main.cpp")
            lsp.managed_root_dir("fakesrv", buf, function() end)
            assert.equals("ok", lsp.buf_state(buf))
            local stopped, detached = 0, 0
            local client = { id = 4343, root_dir = ws.root .. "/app", attached_buffers = { [buf] = true } }
            function client:stop() stopped = stopped + 1 end
            local orig_get, orig_mark, orig_detach = vim.lsp.get_clients, lsp.mark_managed_stop, vim.lsp.buf_detach_client
            local managed = {}
            vim.lsp.get_clients = function(f)
                if f and f.name == "fakesrv" then return { client } end
                return {}
            end
            lsp.mark_managed_stop = function(id) managed[#managed + 1] = id end
            vim.lsp.buf_detach_client = function() detached = detached + 1 end
            local ok, err = pcall(function()
                make_not_loaded(obs)
                lsp._reevaluate_now()
                assert.equals(0, stopped)
                assert.equals(0, detached)
                assert.same({}, managed)
                assert.equals("ok", lsp.buf_state(buf))
                -- A new buffer with no running client is still held/withheld.
                local other = vim.api.nvim_create_buf(true, false)
                vim.api.nvim_buf_set_name(other, root .. "/app/other.cpp")
                local started = 0
                lsp.managed_root_dir("fakesrv", other, function() started = started + 1 end)
                assert.equals(0, started)
                assert.is_true(vim.tbl_contains({ "held", "withheld_daemon", "withheld_error" }, lsp.buf_state(other)))
                vim.api.nvim_buf_delete(other, { force = true })
            end)
            vim.lsp.get_clients, lsp.mark_managed_stop, vim.lsp.buf_detach_client = orig_get, orig_mark, orig_detach
            vim.api.nvim_buf_delete(buf, { force = true })
            assert(ok, err)
        end

        it("an unavailable configuration stops no running client; its buffers stay ok", function()
            running_client_case(function(obs)
                obs._lsp_read = { state = nil }
                wait_phase("unavailable")
            end)
        end)

        it("a failed (error) reload stops no running client", function()
            running_client_case(function(obs)
                obs._lsp_read = { state = dstate({ state = "error", ready = false, projects = {} }) }
                wait_phase("unavailable")
            end)
        end)

        it("waiting while connected (daemon reports unloaded) stops no running client", function()
            running_client_case(function(obs)
                obs._lsp_read = { state = dstate({ state = "unloaded", ready = false, projects = {} }) }
                wait_phase("waiting")
            end)
        end)
    end)

    describe("options", function()
        local notes, saved_notify
        before_each(function()
            notes = {}
            saved_notify = vim.notify
            vim.notify = function(msg, level) notes[#notes + 1] = { msg = msg, level = level } end
        end)
        after_each(function()
            vim.notify = saved_notify
        end)

        it("set_option goes through the daemon, applied from the read back", function()
            local _, calls = fake_obs(function(m)
                if m == "get" then return dstate() end
                if m == "set_option" then return { outcome = "ok" } end
            end)
            local done
            assert.is_true(require("loomworks").set_lsp_option("clangd", "clang_tidy", false,
                function(ok, err) done = { ok, err } end))
            assert.is_true(vim.wait(2000, function() return done ~= nil end, 10))
            assert.same({ true }, done)
            assert.equals("set_option", calls[1].method)
            assert.same({ server = "clangd", key = "clang_tidy", value = false }, calls[1].args)
            assert.is_true(vim.wait(2000, function() return #calls >= 2 and calls[2].method == "get" end, 10))
            assert.same({}, notes)
        end)

        it("every other outcome is an error naming what happened, nothing written", function()
            local reply
            local obs = fake_obs(function(m) if m == "set_option" then return reply[1], reply[2] end end)
            local ops = require("loomworks.daemon.editor_ops")
            local function try(r)
                reply = r
                local done
                ops.set_lsp_option(nil, "clangd", "clang_tidy", true, function(ok, err) done = { ok, err } end)
                assert.is_true(vim.wait(2000, function() return done ~= nil end, 10))
                assert.is_false(done[1])
                assert.equals(vim.log.levels.ERROR, notes[#notes].level)
                return done[2]
            end
            assert.equals("invalid: set_option: unknown key nope",
                try({ nil, { code = "invalid_args", message = "set_option: unknown key nope" } }))
            assert.is_nil(obs._degraded)
            assert.is_true(obs:can_call("set_option"))
            assert.equals("the workspace daemon refused it: user.json changed on disk",
                try({ { outcome = "refused", message = "user.json changed on disk" } }))
            assert.equals("the workspace daemon declined it (stopping)",
                try({ { outcome = "declined", reason = "stopping" } }))
            local err = try({ nil, { code = "internal", message = "no answer" } })
            assert.equals("the call to the workspace daemon failed: no answer", err)
            assert.is_nil(err:find("refused", 1, true))
        end)

        it("not carried: an error, nothing written", function()
            local obs = fake_obs()
            obs._feat[LSP_FEATURE] = "missing"
            obs._why[LSP_FEATURE] = "x"
            local done
            local ok, err = require("loomworks").set_lsp_option("clangd", "clang_tidy", true,
                function(o, e) done = { o, e } end)
            assert.is_false(ok)
            assert.truthy(err:find("does not carry the LSP configuration", 1, true))
            assert.same({ false, err }, done)
        end)
    end)

    describe("views and launches while unloaded (§19.13, §19.16)", function()
        it("the views are never built from the model", function()
            local obs = fake_obs()
            assert.equals("unloaded", views.header().state)
            assert.is_nil(views.projects_index())
            local buf = vim.api.nvim_create_buf(true, false)
            vim.api.nvim_buf_set_name(buf, root .. "/app/main.cpp")
            assert.is_nil(require("loomworks").buf_project(buf))
            assert.is_nil(require("loomworks").buf_status(buf))
            views.set(obs, "header", { root = ws.root, state = "loaded", name = "x" })
            daemon_index(obs)
            assert.equals("app", require("loomworks").buf_project(buf).key)
            vim.api.nvim_buf_delete(buf, { force = true })
        end)

        -- The `daemon`-mode editor's launch target is a `Launch/1.targets`
        -- record (loomworks.daemon.LaunchRef; no model, step 6b-alpha).
        it("a run or debug launch is refused while the workspace is unloaded", function()
            local tracker = require("loomworks.session_tracker")
            -- A model's target is the in-process mode's: never refused here.
            assert.is_nil(tracker.launch_refusal({ _profile = { _workspace = ws } }))
            local target = require("loomworks.daemon.launch_ref").new({ id = "p:1", key = "dev" },
                { kind = "launch", project = { id = "pr:app", key = "app" }, name = "run", label = "run" })
            local obs = fake_obs()
            -- Only a daemon reporting `unloaded` or a lost connection
            -- unloads the workspace: no host binary, or a first connection
            -- still being made, refuses nothing.
            obs.state = "no-binary"
            assert.is_nil(tracker.launch_refusal(target))
            obs.state = "connecting"
            assert.is_nil(tracker.launch_refusal(target))
            obs.state = "connected"
            views.set(obs, "header", { root = ws.root, state = "unloaded" })
            assert.truthy(tracker.launch_refusal(target):find("has not loaded the workspace", 1, true))
            views.set(obs, "header", { root = ws.root, state = "loaded" })
            assert.is_nil(tracker.launch_refusal(target))
            obs:_on_closed(obs.conn)
            assert.truthy(tracker.launch_refusal(target):find(observer.LOST_NOTE, 1, true))
            -- Waiting for the reconnect: still unloaded.
            obs.state = "connecting"
            assert.truthy(tracker.launch_refusal(target):find(observer.LOST_NOTE, 1, true))
        end)

        it("a run or debug launch is not offered while the workspace is unloaded (no target picker)", function()
            local lw = require("loomworks")
            local orig_notify = vim.notify
            local notes = {}
            vim.notify = function(m) notes[#notes + 1] = m end
            local ok, err = pcall(function()
                local obs, calls = fake_obs()
                obs._feat.launch = "available"
                obs._feat.tasks = "subscribed"
                views.set(obs, "workspace", { profiles = { { id = "p:1", key = "dev", active = true, units = {} } },
                    projects = {} })
                local conn = obs.conn
                obs:_on_closed(conn)
                lw.launch_target()
                assert.truthy(notes[#notes]:find(observer.LOST_NOTE, 1, true), notes[#notes])
                -- Nothing asked of the daemon: no `Launch/1.targets` read.
                for _, c in ipairs(calls) do assert.are_not.equal("targets", c.method) end
                -- Loaded again: offered (the profile's targets are read).
                -- Reconnected and loaded again.
                obs._lost, conn.closed, obs.conn = nil, false, conn
                obs.state, obs.mode = "connected", "interfaces"
                obs._feat = { launch = "available", tasks = "subscribed" }
                views.set(obs, "header", { root = ws.root, state = "loaded" })
                views.set(obs, "workspace", { profiles = { { id = "p:1", key = "dev", active = true, units = {} } },
                    projects = {} })
                lw.launch_target()
                local read = false
                for _, c in ipairs(calls) do
                    if c.method == "targets" then
                        read = true
                        assert.same({ id = "p:1" }, c.args.profile)
                    end
                end
                assert.is_true(read, vim.inspect(notes))
            end)
            vim.notify = orig_notify
            assert(ok, err)
        end)
    end)
end)

describe("the observer subscribes to /lsp and reads it (a real daemon)", function()
    local root, env, obs

    local function daemon_mode(name)
        if name == "LOOMWORKS_RUNTIME" then return "daemon" end
        if name == "CI" or name == "LOOMWORKS_NO_DAEMON" then return nil end
        return os.getenv(name)
    end

    before_each(function()
        -- The working copy with `dev` active and app's compile database
        -- declared: one clangd entry (loomworks spec/modules/shell.md).
        root = H.shell_workspace()
        local cfg = vim.json.decode(table.concat(vim.fn.readfile(root .. "/loomworks.json"), "\n"))
        cfg.projects.app.shell.compile_commands = "${build_dir}/compile_commands.json"
        local user = { _meta = { version = 2 }, active_profile = "dev",
            profiles = { dev = { configuration_set = "dev" } }, projects = { app = cfg.projects.app } }
        local f = assert(io.open(root .. "/.lw/user.json", "wb"))
        f:write(H.signed_user(root, user)); f:close()
        env = H.editor_env({ LOOMWORKS_RUNTIME = "daemon" })
        source._reset_changes()
    end)
    after_each(function()
        if obs then obs:stop() end
        obs = nil
        observer.detach()
        H.track_root(root, env)
        if H.daemon(root, env) then H.stop_daemon(root, env) end
        H.cleanup()
    end)

    it("reads the state once discovered, again on `changed`, and waits when the daemon goes", function()
        obs = observer.attach(root, { getenv = daemon_mode, keepalive_ms = 500,
            resolve = function() return "lw" end, relay = H.real_relay() })
        H.track_root(root, env)
        assert.is_true(vim.wait(60000, function() return source.in_use() end, 10), obs:runtime_line())
        assert.equals("unconfigured", source.projects()[1].entries[1].db_state)
        -- A build in the daemon (another client): `changed`, then ready.
        local r = H.lw({ "--no-input", "build", "dev" }, { env = env, cwd = root })
        assert.equals(0, r.code, r.stderr .. r.stdout)
        assert.is_true(vim.wait(60000, function()
            return source.in_use() and source.projects()[1].entries[1].db_state == "ready"
        end, 10), vim.inspect(source.projects()))
        -- The daemon goes (`lw daemon kill`): waiting, nothing in use.
        r = H.lw({ "daemon", "kill" }, { env = env, cwd = root })
        assert.equals(0, r.code, r.stderr .. r.stdout)
        assert.is_true(vim.wait(30000, function()
            local phase, d = source.daemon_phase()
            return phase == "waiting" and d.why == "disconnected"
        end, 10), vim.inspect({ source.daemon_phase() }))
        assert.is_false(source.in_use())
        assert.same({}, source.projects())
    end)

    it("leaves no daemon running", function()
        assert.equals(0, H.survivors)
    end)
end)
