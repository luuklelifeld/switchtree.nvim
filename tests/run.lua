local plugin_root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))
vim.opt.runtimepath:prepend(plugin_root)
vim.cmd("filetype on")
vim.cmd.runtime("plugin/switchtree.lua")
vim.notify = function() end

local worktrees = require("switchtree")
local git = require("switchtree.git")

local failures = 0

local function sh(args, cwd)
    local result = vim.system(args, { cwd = cwd, text = true }):wait()
    assert(result.code == 0, table.concat(args, " ") .. ": " .. (result.stderr or ""))
end

local function write_file(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
end

local function create_repo()
    local base = git.realpath(vim.fn.tempname())
    local main = vim.fs.joinpath(base, "main")
    local feature = vim.fs.joinpath(base, "feature")
    vim.fn.mkdir(main, "p")
    sh({ "git", "init", "-q", "-b", "main" }, main)
    write_file(vim.fs.joinpath(main, "shared.lua"), { "local a = 1", "local b = 2", "local c = 3", "return a + b + c" })
    write_file(vim.fs.joinpath(main, "lib/nested.lua"), { "return {}" })
    sh({ "git", "add", "." }, main)
    sh({ "git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init" }, main)
    sh({ "git", "worktree", "add", "-q", "-b", "feature", feature }, main)
    write_file(vim.fs.joinpath(main, "only_main.lua"), { "return 1" })
    return { main = main, feature = feature }
end

local function reset()
    for _, client in ipairs(vim.lsp.get_clients()) do
        client:stop(true)
    end
    vim.api.nvim_clear_autocmds({ group = vim.api.nvim_create_augroup("worktrees_test", { clear = true }) })
    vim.cmd("silent! only | enew | silent! %bwipeout!")
    worktrees.setup({ confirm_save = false })
end

local function buffer_paths()
    local paths = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        local name = vim.api.nvim_buf_get_name(buf)
        if vim.bo[buf].buflisted and name ~= "" then
            table.insert(paths, git.realpath(name))
        end
    end
    return paths
end

local function test(name, fn)
    reset()
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        print("ok   " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name .. "\n" .. err)
    end
end

local function eq(expected, actual, message)
    if not vim.deep_equal(expected, actual) then
        error(("%s\nexpected: %s\nactual:   %s"):format(message or "", vim.inspect(expected), vim.inspect(actual)), 2)
    end
end

local function fake_server(dispatchers)
    local closing = false
    local request_id = 0
    return {
        request = function(method, _, callback)
            request_id = request_id + 1
            vim.schedule(function()
                if method == "initialize" then
                    callback(nil, { capabilities = {} })
                else
                    callback(nil, vim.NIL)
                end
            end)
            return true, request_id
        end,
        notify = function(method)
            if method == "exit" then
                closing = true
                vim.schedule(function()
                    dispatchers.on_exit(0, 0)
                end)
            end
            return true
        end,
        is_closing = function()
            return closing
        end,
        terminate = function()
            closing = true
        end,
    }
end

local function enable_fake_lsp()
    vim.api.nvim_create_autocmd("FileType", {
        group = "worktrees_test",
        pattern = "lua",
        callback = function(event)
            vim.lsp.start({
                name = "fake",
                cmd = fake_server,
                root_dir = vim.fs.root(event.buf, ".git"),
            }, { bufnr = event.buf })
        end,
    })
end

local function client_roots()
    local roots = {}
    for _, client in ipairs(vim.lsp.get_clients({ name = "fake" })) do
        if not client:is_stopped() then
            table.insert(roots, git.realpath(client.root_dir))
        end
    end
    table.sort(roots)
    return roots
end

test("switches cwd and moves buffers, keeping cursor and windows", function()
    local repo = create_repo()
    vim.cmd.cd(repo.main)
    vim.cmd.edit("shared.lua")
    vim.api.nvim_win_set_cursor(0, { 3, 4 })
    vim.cmd.vsplit("lib/nested.lua")
    vim.cmd.badd("only_main.lua")

    assert(worktrees.switch(repo.feature))

    eq(repo.feature, git.realpath(vim.fn.getcwd()), "cwd")
    eq(2, #vim.api.nvim_list_wins(), "window layout kept")
    eq(vim.fs.joinpath(repo.feature, "lib/nested.lua"), git.realpath(vim.api.nvim_buf_get_name(0)), "current window")
    vim.cmd.wincmd("l")
    eq(vim.fs.joinpath(repo.feature, "shared.lua"), git.realpath(vim.api.nvim_buf_get_name(0)), "other window")
    eq({ 3, 4 }, vim.api.nvim_win_get_cursor(0), "cursor kept")

    for _, path in ipairs(buffer_paths()) do
        assert(git.is_inside(path, repo.feature), "buffer left behind: " .. path)
    end
end)

test("closes buffers whose file is missing, keeping its window", function()
    local repo = create_repo()
    vim.cmd.cd(repo.main)
    vim.cmd.edit("shared.lua")
    vim.cmd.vsplit("only_main.lua")

    assert(worktrees.switch(repo.feature))

    eq(2, #vim.api.nvim_list_wins(), "window layout kept")
    eq({ vim.fs.joinpath(repo.feature, "shared.lua") }, buffer_paths(), "only shared file remains")
end)

test("saves modified buffers before switching", function()
    local repo = create_repo()
    vim.cmd.cd(repo.main)
    vim.cmd.edit("shared.lua")
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "local a = 42" })

    assert(worktrees.switch(repo.feature))

    eq("local a = 42", vim.fn.readfile(vim.fs.joinpath(repo.main, "shared.lua"))[1], "old worktree file saved")
    eq("local a = 1", vim.api.nvim_buf_get_lines(0, 0, 1, false)[1], "new worktree content shown")
end)

test("cancelling the save prompt aborts the switch", function()
    local repo = create_repo()
    worktrees.setup({ confirm_save = true })
    vim.cmd.cd(repo.main)
    vim.cmd.edit("shared.lua")
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "local a = 42" })
    local original_confirm = vim.fn.confirm
    vim.fn.confirm = function()
        return 2
    end

    local switched = worktrees.switch(repo.feature)
    vim.fn.confirm = original_confirm

    eq(false, switched, "switch result")
    eq(repo.main, git.realpath(vim.fn.getcwd()), "cwd unchanged")
    eq(true, vim.bo.modified, "buffer still modified")
end)

test("switches by branch name", function()
    local repo = create_repo()
    vim.cmd.cd(repo.feature)

    assert(worktrees.switch("main"))

    eq(repo.main, git.realpath(vim.fn.getcwd()), "cwd")
end)

test("restarts LSP clients on the new worktree root", function()
    local repo = create_repo()
    enable_fake_lsp()
    vim.cmd.cd(repo.main)
    vim.cmd.edit("shared.lua")
    vim.cmd.badd("lib/nested.lua")
    assert(vim.wait(1000, function()
        return #vim.lsp.get_clients({ bufnr = 0 }) == 1
    end), "client attached in main")
    eq({ repo.main }, client_roots(), "initial client root")

    assert(worktrees.switch(repo.feature))

    assert(vim.wait(1000, function()
        return vim.deep_equal(client_roots(), { repo.feature })
    end), "clients after switch: " .. vim.inspect(client_roots()))
    local attached = vim.lsp.get_clients({ bufnr = 0 })
    eq(1, #attached, "current buffer attached")
    eq(repo.feature, git.realpath(attached[1].root_dir), "attached client root")
end)

test("handles worktrees nested inside the main checkout", function()
    local repo = create_repo()
    local nested = vim.fs.joinpath(repo.main, ".worktrees", "nested")
    sh({ "git", "worktree", "add", "-q", "-b", "nested", nested }, repo.main)
    enable_fake_lsp()
    vim.cmd.cd(repo.main)
    vim.cmd.edit(vim.fs.joinpath(nested, "shared.lua"))
    vim.cmd.edit(vim.fs.joinpath(repo.main, "shared.lua"))
    assert(vim.wait(1000, function()
        return #client_roots() == 2
    end), "two clients before switch")

    assert(worktrees.switch(nested))

    eq({ vim.fs.joinpath(nested, "shared.lua") }, buffer_paths(), "single buffer in nested worktree")
    assert(vim.wait(1000, function()
        return vim.deep_equal(client_roots(), { nested })
    end), "clients after switch: " .. vim.inspect(client_roots()))
end)

test("statusline shows the worktree name and follows switches", function()
    local repo = create_repo()
    vim.cmd.cd(repo.main)
    eq("main", worktrees.statusline(), "before switch")

    assert(worktrees.switch(repo.feature))

    eq("feature", worktrees.statusline(), "after switch")
end)

test("statusline is empty for a repo with a single worktree", function()
    local repo = git.realpath(vim.fn.tempname())
    vim.fn.mkdir(repo, "p")
    sh({ "git", "init", "-q" }, repo)
    vim.cmd.cd(repo)
    eq("", worktrees.statusline(), "single worktree")
end)

test(":Worktree command completes branches", function()
    local repo = create_repo()
    vim.cmd.cd(repo.main)
    eq({ "feature" }, vim.fn.getcompletion("Worktree fea", "cmdline"), "completion")
end)

if failures > 0 then
    print(("%d test(s) failed"):format(failures))
    os.exit(1)
end
print("all tests passed")
