local git = require("switchtree.git")

local M = {}

local function file_path(buf)
    if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
        return nil
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name == "" then
        return nil
    end
    return git.realpath(name)
end

function M.owned_by(root, roots)
    local owned = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        local path = file_path(buf)
        if path and git.owner(path, roots) == root then
            table.insert(owned, { buf = buf, path = path })
        end
    end
    return owned
end

function M.modified(entries)
    return vim.tbl_filter(function(entry)
        return vim.bo[entry.buf].modified
    end, entries)
end

function M.save(entries)
    for _, entry in ipairs(entries) do
        local ok, err = pcall(vim.api.nvim_buf_call, entry.buf, function()
            vim.cmd("silent write")
        end)
        if not ok then
            return false, ("%s: %s"):format(entry.path, err)
        end
    end
    return true
end

local function show_in_window(win, buf)
    local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
    vim.api.nvim_win_set_buf(win, buf)
    local line_count = vim.api.nvim_buf_line_count(buf)
    view.lnum = math.min(view.lnum, line_count)
    view.topline = math.min(view.topline, line_count)
    vim.api.nvim_win_call(win, function()
        vim.fn.winrestview(view)
    end)
end

local function fallback_buffer(win, doomed)
    local alternate = vim.api.nvim_win_call(win, function()
        return vim.fn.bufnr("#")
    end)
    if alternate > 0 and vim.api.nvim_buf_is_valid(alternate) and vim.bo[alternate].buflisted and not doomed[alternate] then
        return alternate
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[buf].buflisted and not doomed[buf] then
            return buf
        end
    end
    return vim.api.nvim_create_buf(true, false)
end

local function delete(buf)
    local ok, err = pcall(vim.api.nvim_buf_delete, buf, {})
    if not ok then
        vim.notify(("Could not close buffer %d: %s"):format(buf, err), vim.log.levels.WARN, { title = "switchtree" })
    end
end

local function is_file(path)
    local stat = vim.uv.fs_stat(path)
    return stat ~= nil and stat.type == "file"
end

function M.migrate(entries, old_root, new_root)
    local moved, closed = {}, {}
    for _, entry in ipairs(entries) do
        local relative = vim.fs.relpath(old_root, entry.path)
        local new_path = relative and vim.fs.joinpath(new_root, relative)
        if new_path and is_file(new_path) then
            table.insert(moved, { buf = entry.buf, path = new_path })
        else
            table.insert(closed, entry.buf)
        end
    end

    for _, item in ipairs(moved) do
        local new_buf = vim.fn.bufadd(item.path)
        vim.bo[new_buf].buflisted = vim.bo[item.buf].buflisted
        for _, win in ipairs(vim.fn.win_findbuf(item.buf)) do
            show_in_window(win, new_buf)
        end
        delete(item.buf)
    end

    local doomed = {}
    for _, buf in ipairs(closed) do
        doomed[buf] = true
    end
    for _, buf in ipairs(closed) do
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            vim.api.nvim_win_set_buf(win, fallback_buffer(win, doomed))
        end
        delete(buf)
    end

    return { moved = #moved, closed = #closed }
end

return M
