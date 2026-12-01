--- loomworks/auto_load.lua — Auto-load decision logic and workspace trigger.
---
--- Pure decision function (decide) + side-effectful trigger (check_cwd).
--- The plugin entry point sets up autocmds that call check_cwd.

local M = {}

--- Decide what action to take for auto-loading.
--- Pure function: no side effects, fully testable.
---
--- @param opts { mode: string|false, config_exists: boolean, user_exists?: boolean, cache_exists: boolean, loaded_root: string|nil, cwd_root: string|nil }
--- @return "load"|"prompt"|"prompt_switch"|"notify"|"skip"
function M.decide(opts)
    if opts.mode == false then return "skip" end
    local has_workspace = opts.config_exists or opts.user_exists
    if not has_workspace then return "skip" end
    if opts.loaded_root then
        if opts.loaded_root == opts.cwd_root then return "skip" end
        return "prompt_switch"
    end

    if opts.mode == "auto" then
        return "load"
    elseif opts.mode == "cached_only" then
        return opts.cache_exists and "load" or "notify"
    elseif opts.mode == "prompt" then
        return opts.cache_exists and "load" or "prompt"
    end

    return "skip"
end

--- Roots an auto-load prompt is open for (spec §13.3): the LSP gate keeps
--- the buffers under them held, with no safety timeout, until it is answered
--- (§9.7).
--- @type table<string, true>
M._prompting = {}

--- Whether an auto-load prompt is open for a root `path` lies under.
--- @param path string
--- @return boolean
function M.prompting(path)
    if type(path) ~= "string" or path == "" then return false end
    local under = require("loomworks.views").under
    for root in pairs(M._prompting) do
        if under(root, path) then return true end
    end
    return false
end

--- Ask whether to load the workspace at `root`; "y" loads it. Any other
--- answer (or none) emits `auto_load_declined` with the root, so the buffers
--- the gate held for it take the fallback (§9.7).
--- @param root string
--- @param prompt string
local function ask(root, prompt)
    local lw = require("loomworks")
    M._prompting[root] = true
    vim.ui.input({ prompt = prompt }, function(input)
        M._prompting[root] = nil
        if input and input:lower() == "y" then
            lw.setup({ root = root })
            -- Loaded: the new workspace resolves the held buffers.
            if lw.workspace_root() ~= nil then return end
        end
        lw._emit("auto_load_declined", root)
    end)
end

--- Check cwd and perform auto-load if appropriate.
--- Called by autocmds and on plugin load. The root is resolved with the same
--- upward search `lw` uses (root_finder, spec §1.1/§13.2): it walks up from
--- cwd, through submodules to their superproject's workspace, but never past
--- a repository root or a linked worktree's root.
function M.check_cwd()
    local lw = require("loomworks")
    local mode = lw._auto_load_mode()

    local found = require("loomworks.root_finder").find(vim.fn.getcwd())
    -- No workspace on the way up: nothing to load (decide → "skip").
    local cwd_root = found and vim.fs.normalize(found) or nil
    local config_exists, user_exists, cache_exists = false, false, false
    if cwd_root then
        config_exists = vim.uv.fs_stat(cwd_root .. "/loomworks.json") ~= nil
        -- lw 0.2.0's `.lw/` names first, then those of an earlier release
        -- (spec §13.2 "Workspace state directory").
        local function either(new, legacy)
            return vim.uv.fs_stat(cwd_root .. "/" .. new) ~= nil
                or vim.uv.fs_stat(cwd_root .. "/" .. legacy) ~= nil
        end
        user_exists = either(".lw/user.json", ".nvim/loomworks.user.json")
        cache_exists = either(".lw/cache.json", ".nvim/loomworks.cache.json")
    end

    -- (In `daemon` mode the root the editor observes the daemon of: it holds
    -- no model, step 6b-α.)
    local loaded_root = lw.loaded_root()

    local action = M.decide({
        mode = mode,
        config_exists = config_exists,
        user_exists = user_exists,
        cache_exists = cache_exists,
        loaded_root = loaded_root,
        cwd_root = cwd_root,
    })

    if action == "load" then
        lw.setup({ root = cwd_root })
    elseif action == "notify" then
        vim.notify(
            "loomworks: workspace found at " .. cwd_root .. " (run :LoomworksInit to load)",
            vim.log.levels.INFO
        )
    elseif action == "prompt" then
        ask(cwd_root, "Workspace found at " .. cwd_root .. ", load? (y/n) ")
    elseif action == "prompt_switch" then
        local name = vim.fn.fnamemodify(cwd_root, ":t")
        ask(cwd_root, "Switch workspace to " .. name .. "? (y/n) ")
    end
end

return M
