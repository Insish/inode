local api, uv = vim.api, vim.uv
local paths = require("paths")
local root = paths.root
local links = require("links")
local M = {}

local function absolute(name)
    return vim.fs.joinpath(root, name)
end

local function check(ok, message)
    if not ok then error(message, 0) end
    return ok
end

local function directory(name)
    local dir = root
    for part in name:gmatch("[^/]+") do
        check(not part:match("^%.") and not part:find("[\r\n]"), "Invalid folder")
        dir = vim.fs.joinpath(dir, part)
        local stat = uv.fs_lstat(dir)
        if stat then
            check(stat.type == "directory", "Not a directory: " .. part)
        else
            check(uv.fs_mkdir(dir, 448))
        end
    end
end

local function available(name)
    local path = absolute(name)
    check(not uv.fs_lstat(path) and vim.fn.bufnr(path) == -1, "Already exists: " .. name)
end

-- libuv's rename replaces the destination. Linux supports an atomic no-replace flag.
local function linux_rename()
    local ffi = require("ffi")
    ffi.cdef[[
        int renameat2(int, const char *, int, const char *, unsigned int);
        char *strerror(int);
    ]]
    local rename = ffi.C.renameat2
    local at_fdcwd, noreplace = -100, 1
    return function(from, to)
        if rename(at_fdcwd, from, at_fdcwd, to, noreplace) ~= 0 then
            error(ffi.string(ffi.C.strerror(ffi.errno())) .. ": " .. to, 0)
        end
    end
end

local native, rename_new = pcall(linux_rename)
if not native then
    rename_new = function(from, to)
        check(not uv.fs_lstat(to), "Already exists: " .. to)
        check(uv.fs_rename(from, to))
    end
end

local function unchanged(path, version)
    check(version ~= "missing" and paths.version(path) == version, "File changed outside inode: " .. path)
end

local function write(path, text)
    local fd = check(uv.fs_open(path, "wx", 384))
    local size, err = uv.fs_write(fd, text, 0)
    uv.fs_close(fd)
    if size ~= #text then
        uv.fs_unlink(path)
        error(err or "Incomplete write", 0)
    end
end

function M.create_note(name)
    local fd, err = uv.fs_open(absolute(name), "wx", 384)
    if not fd then return nil, err end
    return uv.fs_close(fd)
end

local function visible(name)
    return not name:match("^%.") and not name:find("/.", 1, true)
end

local function changes(relocate, trash)
    local buffers, edits = {}, {}
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if vim.bo[buf].buftype ~= "" or not (api.nvim_buf_is_loaded(buf) or vim.bo[buf].buflisted) then
            goto continue
        end
        local name = vim.fs.relpath(root, api.nvim_buf_get_name(buf))
        if name and visible(name) and name:match("%.md$") then
            local moved = relocate(name) ~= name
            if vim.bo[buf].modified and (moved or (not trash and
                links.relocate(api.nvim_buf_get_lines(buf, 0, -1, false), name, name, relocate))) then
                error("Save changes first: " .. name, 0)
            end
            buffers[name] = buf
        end
        ::continue::
    end
    if trash then return buffers, edits end
    for name, kind in vim.fs.dir(root, { depth = math.huge, skip = visible }) do
        if kind == "file" and visible(name) and name:match("%.md$") then
            local path = absolute(name)
            local version = paths.version(path)
            local lines = vim.fn.readfile(path, "b")
            local text = links.relocate(lines, name, relocate(name), relocate)
            if text then
                local buf = buffers[name]
                check(not buf or not vim.bo[buf].modified, "Save changes first: " .. name)
                table.insert(edits, { name = name, text = text, version = version })
            end
        end
    end
    return buffers, edits
end

-- Stage replacements before moving the source. Keep originals until every rename succeeds.
local function apply(old, new, edits, relocate, version)
    local stage = check(uv.fs_mkdtemp(absolute(".move-XXXXXX")))
    local moved = false
    local ok, err = pcall(function()
        for i, edit in ipairs(edits) do
            edit.temp = stage .. "/" .. i
            write(edit.temp, edit.text)
        end
        unchanged(absolute(old), version)
        for _, edit in ipairs(edits) do
            unchanged(absolute(edit.name), edit.version)
        end
        rename_new(absolute(old), absolute(new))
        moved = true
        for _, edit in ipairs(edits) do
            edit.path = absolute(relocate(edit.name))
            rename_new(edit.path, edit.temp .. ".bak")
            edit.saved = true
            -- Check the actual file captured by rename, even if it changed after the scan.
            unchanged(edit.temp .. ".bak", edit.version)
            local replacement = paths.version(edit.temp)
            rename_new(edit.temp, edit.path)
            edit.installed = replacement
        end
    end)
    for _, edit in ipairs(edits) do
        if edit.saved then
            if ok then
                uv.fs_unlink(edit.temp .. ".bak")
            else
                if edit.installed then
                    unchanged(edit.path, edit.installed)
                    rename_new(edit.path, edit.temp)
                end
                rename_new(edit.temp .. ".bak", edit.path)
            end
        end
        if edit.temp then uv.fs_unlink(edit.temp) end
    end
    uv.fs_rmdir(stage)
    if not ok then
        if moved then rename_new(absolute(new), absolute(old)) end
        error(err, 0)
    end
end

function M.rename_buffer(buf, path)
    local old = api.nvim_buf_get_name(buf)
    api.nvim_buf_set_name(buf, path)
    -- Neovim keeps the former name as an unloaded alternate buffer.
    local alternate = vim.fn.bufnr(old)
    if alternate > 0 and not api.nvim_buf_is_loaded(alternate) and vim.fn.buflisted(alternate) == 0 then
        api.nvim_buf_delete(alternate, {})
    end
end

local function move(old, new, trash)
    check(not paths.reserved(new), "Reserved: " .. new)
    check(uv.fs_realpath(absolute(old)) == absolute(old), "Invalid source")
    check(not vim.startswith(new, old .. "/"), "Cannot move a folder into itself")
    local version = paths.version(absolute(old))
    local function relocate(name)
        if name == old or vim.startswith(name, old .. "/") then return new .. name:sub(#old + 1) end
        return name
    end
    local buffers, edits = changes(relocate, trash)
    if trash then
        local bin = absolute(".trash")
        if not uv.fs_lstat(bin) then check(uv.fs_mkdir(bin, 448)) end
        check(uv.fs_lstat(bin).type == "directory", "Invalid trash folder")
    else
        directory(new:match("^(.*)/") or "")
    end
    available(new)
    for name in pairs(buffers) do
        if name ~= old and relocate(name) ~= name then available(relocate(name)) end
    end
    apply(old, new, edits, relocate, version)
    if trash then
        local deleted = {}
        for name, buf in pairs(buffers) do
            if relocate(name) ~= name then deleted[buf] = true end
        end
        return require("tabs").remove(deleted)
    end
    local reload = {}
    for name, buf in pairs(buffers) do
        if relocate(name) ~= name then
            M.rename_buffer(buf, absolute(relocate(name)))
            -- A renamed buffer must read its new path before :update accepts an existing file.
            reload[buf] = true
        end
    end
    for _, edit in ipairs(edits) do
        local buf = buffers[edit.name]
        if buf then reload[buf] = true end
    end
    for buf in pairs(reload) do
        if api.nvim_buf_is_loaded(buf) then
            api.nvim_buf_call(buf, function() vim.cmd("silent keepjumps edit!") end)
        else
            vim.b[buf].disk_version = paths.version(api.nvim_buf_get_name(buf))
        end
    end
    vim.cmd.redrawtabline()
end

local function prompt(label, default)
    local value = vim.trim(vim.fn.input(label, default or ""))
    if value ~= "" then return value end
end

function M.run(key, entry)
    local old = entry and entry.path or ""
    local parent = old:match("^(.*/)") or ""
    local folder = entry and entry.folder
    if key == "a" or key == "A" then
        local dir = folder and old .. "/" or parent
        local name = prompt(key == "a" and "New note: " or "New folder: ", dir)
        if not name or name == dir then return end
        check(visible(name) and not name:match("^/") and not name:match("/$") and not name:find("//"), "Invalid path")
        if key == "A" then
            check(not paths.reserved(name), "Reserved: " .. name)
            available(name)
            directory(name)
        else
            name = paths.note_name(name)
            check(name == "inbox.md" or not paths.reserved(name), "Reserved: " .. name)
            directory(name:match("^(.*)/") or "")
            available(name)
            check(M.create_note(name))
        end
        return name, key == "a"
    end
    if not entry then return end
    if key == "y" then
        vim.fn.setreg("+", old)
        vim.fn.setreg('"', old)
        vim.notify(old)
        return
    end
    check(old ~= "inbox.md" and old ~= "assets", "Reserved: " .. old)
    if key == "d" then
        if vim.fn.confirm("Move " .. old .. " to trash?", "&Yes\n&No", 2) ~= 1 then return end
        move(old, ".trash/" .. os.date("%Y%m%d-%H%M%S-") .. entry.name, true)
        return parent:sub(1, -2)
    end
    local new
    if key == "r" then
        local name = prompt("Rename: ", folder and entry.name or entry.name:sub(1, -4))
        if not name then return end
        check(visible(name) and not name:find("/"), "Enter a name without folders")
        new = parent .. (folder and name or name:gsub("%.md$", "") .. ".md")
    else
        local dir = prompt("Destination folder (/ for root): ", parent)
        if not dir then return end
        if dir == "/" then dir = folder and "" or "unsorted" end
        check(visible(dir) and not dir:match("^/") and not dir:find("//"), "Invalid folder")
        new = dir:gsub("/$", "")
        new = (new == "" and "" or new .. "/") .. entry.name
    end
    if new == old then return end
    move(old, new, false)
    return new
end

return M
