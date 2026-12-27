local M = { root = vim.fn.getcwd() }

function M.current()
    return vim.fs.relpath(M.root, vim.api.nvim_buf_get_name(0)) or "."
end

function M.relative(source, target)
    local from = vim.split(source, "/", { plain = true })
    local to = vim.split(target, "/", { plain = true })
    local i = 1
    while i < #from and from[i] == to[i] do i = i + 1 end
    return ("../"):rep(#from - i) .. table.concat(to, "/", i)
end

return M
