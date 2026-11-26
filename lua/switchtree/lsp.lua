local git = require("switchtree.git")

local M = {}

local function client_roots(client)
    local roots = {}
    if client.root_dir then
        table.insert(roots, git.realpath(client.root_dir))
    end
    for _, folder in ipairs(client.workspace_folders or {}) do
        table.insert(roots, git.realpath(vim.uri_to_fname(folder.uri)))
    end
    return roots
end

function M.owned_by(root, roots)
    return vim.tbl_filter(function(client)
        for _, client_root in ipairs(client_roots(client)) do
            if git.owner(client_root, roots) == root then
                return true
            end
        end
        return false
    end, vim.lsp.get_clients())
end

function M.stop(clients)
    for _, client in ipairs(clients) do
        client:stop()
    end
end

return M
