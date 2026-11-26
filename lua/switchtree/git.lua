local M = {}

local function run(args, cwd)
    local result = vim.system(args, { cwd = cwd, text = true }):wait()
    if result.code ~= 0 then
        return nil, vim.trim(result.stderr or "")
    end
    return vim.trim(result.stdout or "")
end

function M.realpath(path)
    local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
    absolute = absolute:gsub("(.)/$", "%1")
    local resolved = vim.uv.fs_realpath(absolute)
    if resolved then
        return resolved
    end
    local parent = vim.fs.dirname(absolute)
    if parent == absolute then
        return absolute
    end
    return vim.fs.joinpath(M.realpath(parent), vim.fs.basename(absolute))
end

function M.is_inside(path, root)
    if not path or not root then
        return false
    end
    return vim.fs.relpath(root, path) ~= nil
end

function M.owner(path, roots)
    local deepest
    for _, root in ipairs(roots) do
        if M.is_inside(path, root) and (not deepest or #root > #deepest) then
            deepest = root
        end
    end
    return deepest
end

function M.toplevel(cwd)
    local directory = cwd or vim.fn.getcwd()
    if vim.fn.isdirectory(directory) == 0 then
        return nil, "Not a directory: " .. directory
    end
    local out, err = run({ "git", "rev-parse", "--show-toplevel" }, directory)
    if not out then
        return nil, err
    end
    return M.realpath(out)
end

function M.list(cwd)
    local out, err = run({ "git", "worktree", "list", "--porcelain" }, cwd or vim.fn.getcwd())
    if not out then
        return nil, err
    end

    local worktrees = {}
    local current
    for line in vim.gsplit(out, "\n") do
        local key, value = line:match("^(%S+)%s?(.*)$")
        if key == "worktree" then
            current = { path = M.realpath(value) }
            table.insert(worktrees, current)
        elseif current and key == "HEAD" then
            current.head = value
        elseif current and key == "branch" then
            current.branch = (value:gsub("^refs/heads/", ""))
        elseif current and key == "bare" then
            current.bare = true
        end
    end

    return vim.tbl_filter(function(worktree)
        return not worktree.bare
    end, worktrees)
end

function M.label(worktree)
    if worktree.branch then
        return worktree.branch
    end
    return ("(detached %s)"):format((worktree.head or ""):sub(1, 7))
end

return M
