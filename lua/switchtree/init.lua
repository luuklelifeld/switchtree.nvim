local git = require("switchtree.git")
local buffers = require("switchtree.buffers")
local lsp = require("switchtree.lsp")

local M = {}

local config = {
    confirm_save = true,
}

local status

vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained" }, {
    group = vim.api.nvim_create_augroup("switchtree", { clear = true }),
    callback = function()
        status = nil
    end,
})

local function notify(message, level)
    vim.notify(message, level or vim.log.levels.INFO, { title = "switchtree" })
end

function M.setup(opts)
    config = vim.tbl_deep_extend("force", config, opts or {})
end

local function resolve(target, worktrees)
    for _, worktree in ipairs(worktrees) do
        if worktree.branch == target then
            return worktree.path
        end
    end
    return git.toplevel(git.realpath(vim.fn.expand(target)))
end

local function ensure_saved(entries)
    local unsaved = buffers.modified(entries)
    if #unsaved == 0 then
        return true
    end
    if config.confirm_save then
        local message = ("%d unsaved buffer(s) in this worktree."):format(#unsaved)
        if vim.fn.confirm(message, "&Save all\n&Cancel", 2) ~= 1 then
            return false
        end
    end
    local ok, err = buffers.save(unsaved)
    if not ok then
        notify("Switch aborted, could not save " .. err, vim.log.levels.ERROR)
    end
    return ok
end

function M.switch(target)
    local old_root, err = git.toplevel()
    if not old_root then
        notify("Not inside a git worktree: " .. err, vim.log.levels.WARN)
        return false
    end

    local worktrees = git.list(old_root) or {}
    local new_root, resolve_err = resolve(target, worktrees)
    if not new_root then
        notify(("Not a worktree: %s (%s)"):format(target, resolve_err), vim.log.levels.WARN)
        return false
    end
    if new_root == old_root then
        notify("Already in " .. vim.fn.fnamemodify(new_root, ":~"))
        return false
    end

    local roots = vim.tbl_map(function(worktree)
        return worktree.path
    end, worktrees)
    table.insert(roots, old_root)
    table.insert(roots, new_root)

    local entries = buffers.owned_by(old_root, roots)
    if not ensure_saved(entries) then
        return false
    end

    local clients = lsp.owned_by(old_root, roots)
    vim.cmd.cd(vim.fn.fnameescape(new_root))
    local result = buffers.migrate(entries, old_root, new_root)
    lsp.stop(clients)

    vim.api.nvim_exec_autocmds("User", {
        pattern = "WorktreeSwitched",
        data = { from = old_root, to = new_root },
    })

    local label = vim.fn.fnamemodify(new_root, ":t")
    for _, worktree in ipairs(worktrees) do
        if worktree.path == new_root then
            label = git.label(worktree)
        end
    end
    local summary = ("Switched to %s (%s)"):format(label, vim.fn.fnamemodify(new_root, ":~"))
    if result.closed > 0 then
        summary = summary .. (", closed %d buffer(s) missing in this worktree"):format(result.closed)
    end
    notify(summary)
    return true
end

function M.pick()
    local worktrees, err = git.list()
    if not worktrees then
        notify("Could not list worktrees: " .. err, vim.log.levels.WARN)
        return
    end
    local current = git.toplevel()
    vim.ui.select(worktrees, {
        prompt = "Switch worktree",
        format_item = function(worktree)
            local marker = worktree.path == current and "* " or "  "
            return ("%s%s  %s"):format(marker, git.label(worktree), vim.fn.fnamemodify(worktree.path, ":~"))
        end,
    }, function(choice)
        if choice then
            M.switch(choice.path)
        end
    end)
end

function M.statusline()
    if status then
        return status
    end
    status = ""
    local root = git.toplevel()
    if root and #(git.list(root) or {}) > 1 then
        status = vim.fn.fnamemodify(root, ":t")
    end
    return status
end

function M.complete(lead)
    local candidates = {}
    for _, worktree in ipairs(git.list() or {}) do
        if worktree.branch then
            table.insert(candidates, worktree.branch)
        end
        table.insert(candidates, vim.fn.fnamemodify(worktree.path, ":~"))
    end
    return vim.tbl_filter(function(candidate)
        return vim.startswith(candidate, lead)
    end, candidates)
end

return M
