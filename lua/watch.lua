local api, uv = vim.api, vim.uv
local paths = require("paths")
local files = require("files")
local watchers = {}
local pending = false

local function visible(name)
    return not name:match("^%.") and not name:find("/.", 1, true)
end

local function missing_notes()
    local missing = {}
    for _, buf in ipairs(api.nvim_list_bufs()) do
        local version = vim.b[buf].disk_version
        if version and version ~= "missing" and vim.bo[buf].buflisted and not vim.bo[buf].modified then
            local path = api.nvim_buf_get_name(buf)
            local name = vim.fs.relpath(paths.root, path)
            if name and visible(name) and name:match("%.md$") and not uv.fs_lstat(path) then
                missing[version] = buf
            end
        end
    end
    return missing
end

local function follow(buf, path, moved)
    local stat = uv.fs_lstat(path)
    if not stat or stat.nlink ~= 1 or uv.fs_realpath(path) ~= path or vim.fn.filereadable(path) == 0 then return end
    local existing = vim.fn.bufnr(path)
    if existing > 0 and existing ~= buf then return end
    local old = api.nvim_buf_get_name(buf)
    if uv.fs_lstat(old) or vim.bo[buf].modified or paths.version(path) ~= vim.b[buf].disk_version then return end
    files.rename_buffer(buf, path)
    if api.nvim_buf_is_loaded(buf) then
        api.nvim_buf_call(buf, function()
            local view = vim.fn.winsaveview()
            vim.cmd("silent keepjumps edit")
            vim.fn.winrestview(view)
        end)
    end
    moved[vim.fs.relpath(paths.root, old)] = vim.fs.relpath(paths.root, path)
end

local refresh
local function changed(err, name, events)
    if pending or not (err or events.rename) or (name and name:match("^%.")) then return end
    pending = true
    vim.defer_fn(function()
        pending = false
        if vim.v.exiting == vim.NIL then refresh() end
    end, 60)
end

-- On Linux a directory watch only reports its immediate children.
local function watch(path)
    local stat = uv.fs_lstat(path)
    if not stat or stat.type ~= "directory" then return end
    local previous = watchers[path]
    if previous then
        if previous.dev == stat.dev and previous.ino == stat.ino then return end
        previous.handle:close()
        watchers[path] = nil
    end
    local handle = uv.new_fs_event()
    if handle and handle:start(path, {}, changed) then
        watchers[path] = { handle = handle, dev = stat.dev, ino = stat.ino }
    elseif handle then
        handle:close()
    end
end

refresh = function()
    local missing, moved = missing_notes(), {}
    local dirs = { [paths.root] = true }
    watch(paths.root)
    for name, kind in vim.fs.dir(paths.root, { depth = math.huge, skip = visible }) do
        if kind == "directory" and visible(name) then
            local path = vim.fs.joinpath(paths.root, name)
            dirs[path] = true
            watch(path)
        elseif next(missing) and kind == "file" and visible(name) and name:match("%.md$") then
            local path = vim.fs.joinpath(paths.root, name)
            local buf = missing[paths.version(path)]
            if buf then
                local ok, err = pcall(follow, buf, path, moved)
                if not ok then vim.notify(tostring(err), vim.log.levels.WARN) end
            end
        end
    end
    for path, entry in pairs(watchers) do
        if not dirs[path] then
            entry.handle:close()
            watchers[path] = nil
        end
    end
    if next(moved) then vim.cmd.redrawtabline() end
    api.nvim_exec_autocmds("User", { pattern = "InodeFilesChanged", data = moved })
end

api.nvim_create_autocmd("VimEnter", { once = true, callback = refresh })
api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
        for _, entry in pairs(watchers) do entry.handle:close() end
    end,
})
