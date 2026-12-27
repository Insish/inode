local api, uv = vim.api, vim.uv
local root = require("paths").root
local M = {}

local function version(path)
    local stat = uv.fs_lstat(path)
    if not stat then return "missing" end
    return table.concat({ stat.ino, stat.size, stat.mtime.sec, stat.mtime.nsec }, ":")
end

api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufWritePost" }, {
    pattern = "*.md",
    callback = function(event)
        local path = api.nvim_buf_get_name(event.buf)
        if event.file ~= path and vim.fn.fnamemodify(event.file, ":p") ~= path then return end
        vim.b[event.buf].disk_version = version(path)
        vim.b[event.buf].save_error = nil
    end,
})

function M.save()
    if not vim.bo.modified or vim.bo.buftype ~= "" or vim.bo.readonly or not vim.bo.modifiable then return end
    local path = api.nvim_buf_get_name(0)
    local name = vim.fs.relpath(root, path)
    if not name or not name:match("%.md$") or name:match("^%.") or name:find("/.", 1, true) then return end
    if not vim.b.disk_version or vim.b.save_error or vim.b.autosaving then return end

    local current = version(path)
    local err
    if current ~= vim.b.disk_version then
        err = "File changed outside inode"
    elseif uv.fs_realpath(vim.fs.dirname(path)) ~= vim.fs.dirname(path)
        or (current ~= "missing" and uv.fs_realpath(path) ~= path) then
        err = "Invalid note path"
    else
        vim.b.autosaving = current ~= "missing"
        local ok, message = pcall(vim.cmd, "silent keepjumps update")
        vim.b.autosaving = nil
        if ok then return end
        err = message
    end
    vim.b.save_error = true
    vim.notify("Autosave stopped for " .. name .. ": " .. err, vim.log.levels.ERROR)
end

api.nvim_create_autocmd({
    "TextChanged", "TextChangedI", "TextChangedP", "InsertLeave", "BufLeave", "FocusLost", "QuitPre",
}, {
    nested = true,
    callback = M.save,
})

return M
