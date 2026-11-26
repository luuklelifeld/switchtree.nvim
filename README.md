# switchtree.nvim

Switch between git worktrees without restarting Neovim.

On switch it:

1. Checks for unsaved buffers in the current worktree and asks to save them (or cancel).
2. `:cd`s to the target worktree (fires `DirChanged`, so file trees and pickers follow).
3. Re-opens every file buffer at the same relative path in the target worktree, keeping window layout and cursor/scroll position. Buffers whose file doesn't exist in the target are closed; their windows stay open on another buffer.
4. Stops LSP clients rooted in the old worktree. Clients for the new worktree start as the moved buffers load, through the usual `vim.lsp.enable` / lspconfig `FileType` autocmds.
5. Fires `User WorktreeSwitched` with `data = { from = <old root>, to = <new root> }`.

Terminal and other non-file buffers are left as they are.

Requires Neovim 0.11+.

## Setup

```lua
{
    dir = "~/dev/personal/switchtree.nvim",
    cmd = "Worktree",
    config = function()
        require("switchtree").setup({
            confirm_save = true, -- false: save modified buffers without asking
        })
    end,
}
```

## Usage

- `:Worktree`: pick a worktree with `vim.ui.select` (fzf-lua, snacks and similar take over if they register a `ui.select`).
- `:Worktree <branch|path>`: switch directly. Completes branch names and paths.
- `require("switchtree").switch(branch_or_path)`
- `require("switchtree").pick()`

### Statusline

`require("switchtree").statusline()` returns the current worktree's folder name, or `""` when the repo has only one worktree. The value is cached and refreshed on `DirChanged` and `FocusGained`, so it's cheap to call on every redraw.

```lua
-- lualine
lualine_b = {
    { function() return require("switchtree").statusline() end, icon = "󰙅" },
    "branch",
}
```

### Events

```lua
vim.api.nvim_create_autocmd("User", {
    pattern = "WorktreeSwitched",
    callback = function(event)
        print(event.data.from, "->", event.data.to)
    end,
})
```

## Tests

```sh
make test
```

