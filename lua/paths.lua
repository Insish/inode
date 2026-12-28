local root = vim.fn.getcwd()
local M = { root = root, state = vim.fs.joinpath(vim.fs.dirname(root), ".inode") }

function M.note_name(name)
    name = name:gsub("%.md$", "") .. ".md"
    if name == "inbox.md" or name:find("/", 1, true) then return name end
    return "unsorted/" .. name
end

function M.version(path)
    local stat = vim.uv.fs_lstat(path)
    if not stat then return "missing" end
    return table.concat({ stat.dev, stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec }, ":")
end

function M.reserved(name)
    return name == "assets" or vim.startswith(name, "assets/")
        or name == "inbox.md" or vim.startswith(name, "inbox.md/")
end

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
