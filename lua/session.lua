local api, uv = vim.api, vim.uv
local paths = require("paths")
local root, state = paths.root, paths.state
local file = vim.fs.joinpath(state, "session.json")
local M = {}

local function note_path(name)
    if type(name) ~= "string" or not name:match("%.md$") or name:match("^[./]")
        or name:find("/.", 1, true) or name:find("[%c]") then return end
    local path = vim.fs.joinpath(root, name)
    local stat = uv.fs_lstat(path)
    if stat and stat.type == "file" and uv.fs_realpath(path) == path and vim.fn.filereadable(path) == 1 then
        return path
    end
end

local function read()
    local data = vim.json.decode(vim.fn.readfile(file, "", 1)[1])
    if type(data) == "table" and vim.islist(data) then return data end
end

function M.restore(tabs, recent)
    local panes, seen = {}, {}
    if vim.fn.filereadable(file) == 0 then return panes end
    local ok, entries = pcall(read)
    if not ok or not entries then return panes end
    for i, entry in ipairs(entries) do
        local path = type(entry) == "table" and note_path(entry.name)
        if path and not seen[path] then
            seen[path] = true
            -- Hidden tabs load their Markdown only on the first visit.
            local buf = vim.fn.bufadd(path)
            if buf > 0 then
                vim.bo[buf].buflisted = true
                vim.b[buf].disk_version = paths.version(path)
                table.insert(tabs, buf)
                recent[buf] = type(entry.rank) == "number" and -entry.rank or -i
                if entry.pane == 1 or entry.pane == 2 then panes[entry.pane] = buf end
                if type(entry.cursor) == "table" then vim.b[buf].session_cursor = entry.cursor end
            end
        end
    end
    return panes
end

function M.restore_cursor(buf)
    local cursor = vim.b[buf].session_cursor
    if not cursor then return end
    vim.b[buf].session_cursor = nil
    local row, col = cursor[1], cursor[2]
    if type(row) ~= "number" or type(col) ~= "number" then return end
    row = math.max(1, math.min(math.floor(row), api.nvim_buf_line_count(buf)))
    local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    col = math.max(0, math.min(math.floor(col), #line))
    api.nvim_win_set_cursor(0, { row, col })
end

local function write(data)
    vim.fn.mkdir(state, "p", 448)
    local fd, temp = uv.fs_mkstemp(file .. ".XXXXXX")
    if not fd then error(temp) end
    local size, err = uv.fs_write(fd, data, 0)
    uv.fs_close(fd)
    if size == #data then
        local ok
        ok, err = uv.fs_rename(temp, file)
        if ok then return end
    end
    uv.fs_unlink(temp)
    error(err or "Incomplete session write")
end

function M.save(tabs, ordered)
    local entries, ranks, panes = {}, {}, {}
    for i, buf in ipairs(ordered) do ranks[buf] = i end
    local windows = require("layout").editors()
    for i, win in ipairs(windows) do panes[api.nvim_win_get_buf(win)] = i end
    for _, buf in ipairs(tabs) do
        local name = vim.fs.relpath(root, api.nvim_buf_get_name(buf))
        if note_path(name) and vim.bo[buf].buftype == "" then
            local pane = panes[buf]
            local cursor = pane and api.nvim_win_get_cursor(windows[pane])
                or vim.b[buf].session_cursor or api.nvim_buf_get_mark(buf, '"')
            table.insert(entries, { name = name, cursor = cursor, rank = ranks[buf], pane = pane })
        end
    end
    if #entries == 0 and not uv.fs_lstat(file) then return end
    write(vim.json.encode(entries))
end

return M
