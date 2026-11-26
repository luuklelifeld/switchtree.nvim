if vim.g.loaded_switchtree then
    return
end
vim.g.loaded_switchtree = true

vim.api.nvim_create_user_command("Worktree", function(args)
    local worktrees = require("switchtree")
    if args.args == "" then
        worktrees.pick()
    else
        worktrees.switch(args.args)
    end
end, {
    nargs = "?",
    desc = "Switch git worktree",
    complete = function(lead)
        return require("switchtree").complete(lead)
    end,
})
