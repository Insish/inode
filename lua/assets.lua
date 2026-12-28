local api, uv = vim.api, vim.uv
local paths = require("paths")
local dir = paths.root .. "/assets"
local trash = paths.root .. "/.trash"
local tracked = {}
local images = vim.treesitter.query.parse("markdown_inline", "(image (link_destination) @path)")
local M = {}

function M.track(buf, name)
    tracked[buf] = tracked[buf] or {}
    tracked[buf][name] = true
end

local function mentions(text, name)
    return text:find(name, 1, true) or (text:find("%%") and vim.uri_decode(text):find(name, 1, true))
end

-- Check both saved and unsaved references, including ordinary Markdown links.
local function referenced(name)
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.bo[buf].modified then
            if mentions(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n"), name) then return true end
        end
    end
    local function visible(path)
        return not path:match("^%.") and not path:find("/.", 1, true)
    end
    for path, kind, err in vim.fs.dir(paths.root, { depth = math.huge, skip = visible, err = true }) do
        if err then return true end
        if kind == "file" and visible(path) and path:match("%.md$") then
            local lines = vim.fn.readfile(vim.fs.joinpath(paths.root, path))
            if mentions(table.concat(lines, "\n"), name) then return true end
        end
    end
    return false
end

local function transfer(from, to)
    local stat = uv.fs_lstat(from)
    if not stat or stat.type ~= "file" or uv.fs_realpath(from) ~= from then return end
    local ok, err = uv.fs_link(from, to)
    if not ok then error(err) end
    assert(uv.fs_unlink(from))
end

local function collect(buf, note, text, old)
    local found = {}
    for name in text:gmatch("assets/(image%-%d+%-%d+%-%d+%.[a-z0-9]+)") do
        if old[name] then
            found[name] = true
        else
            -- Only actual image nodes can make a file eligible for cleanup.
            local parser = vim.treesitter.get_parser(buf, "markdown")
            parser:parse(true)
            parser:for_each_tree(function(tree, lang)
                if lang:lang() ~= "markdown_inline" then return end
                for _, node in images:iter_captures(tree:root(), buf) do
                    local path = vim.treesitter.get_node_text(node, buf)
                    local file = path:match("assets/(image%-%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-%d%d%d%d%d%d%.[a-z0-9]+)$")
                    if file and paths.relative(note, "assets/" .. file) == path then found[file] = true end
                end
            end)
            break
        end
    end
    return found
end

local function update(event)
    local buf = event.buf
    local filename = api.nvim_buf_get_name(buf)
    local note = vim.fs.relpath(paths.root, filename)
    if not note or note:match("^%.") or note:find("/.", 1, true) or uv.fs_realpath(filename) ~= filename then return end
    local saving = event.event == "BufWritePost"
    if saving and vim.fn.fnamemodify(event.file, ":p") ~= filename then return end
    local old = saving and tracked[buf] or {}
    local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    tracked[buf] = collect(buf, note, text, old or {})
    if not saving or uv.fs_realpath(dir) ~= dir then return end
    for name in pairs(old or {}) do
        if not mentions(text, name) and not referenced(name) then
            if not uv.fs_lstat(trash) then assert(uv.fs_mkdir(trash, 448)) end
            if uv.fs_realpath(trash) == trash then transfer(dir .. "/" .. name, trash .. "/" .. name) end
        end
    end
    -- Undo and cut/paste can bring a previously removed link back.
    for name in pairs(tracked[buf] or {}) do
        if not (old and old[name]) and not uv.fs_lstat(dir .. "/" .. name) and uv.fs_realpath(trash) == trash then
            transfer(trash .. "/" .. name, dir .. "/" .. name)
        end
    end
end

api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, {
    pattern = "*.md",
    callback = function(event)
        local ok, err = pcall(update, event)
        if not ok then vim.notify("Image cleanup skipped: " .. tostring(err), vim.log.levels.WARN) end
    end,
})
api.nvim_create_autocmd("BufWipeout", {
    callback = function(event) tracked[event.buf] = nil end,
})

return M
