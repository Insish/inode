local api = vim.api
local picker = require("picker")
local links = require("links")
local paths = require("paths")
local root = paths.root

local function normalize(text)
    return vim.fn.tolower((text:gsub("’", "'"):gsub("ʼ", "'")))
end

local function visible(name)
    return not name:match("^%.") and not name:find("/.", 1, true)
end

local function read_notes()
    local files = {}
    for name, kind in vim.fs.dir(root, { depth = math.huge, skip = visible }) do
        if kind == "file" and name:match("%.md$") and visible(name) then
            files[name] = true
        end
    end

    -- Closed tabs can still have a loaded buffer with an older copy of the file.
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.bo[buf].modified then
            local name = vim.fs.relpath(root, api.nvim_buf_get_name(buf))
            if name and visible(name) and name:match("%.md$") then
                files[name] = buf
            end
        end
    end

    local notes = {}
    for name, source in pairs(files) do
        local lines
        if source == true then
            local ok, result = pcall(vim.fn.readfile, vim.fs.joinpath(root, name))
            if ok then lines = result end
        else
            lines = api.nvim_buf_get_lines(source, 0, -1, false)
        end
        if lines then
            local title = (lines[1] or ""):match("^#%s+(.+)") or vim.fs.basename(name):sub(1, -4)
            local label = title .. "  ·  " .. name
            table.insert(notes, { name = name, title = title, key = normalize(title), lines = lines, label = label })
        end
    end
    table.sort(notes, function(a, b) return a.label < b.label end)
    return notes
end

local function new_name(folder, query, names)
    local stem = query:gsub("%.md$", ""):gsub("[^a-z0-9]+", "-"):gsub("^%-", ""):gsub("%-$", "")
    if stem == "" then stem = os.date("note-%Y%m%d-%H%M%S") end
    stem = folder .. stem
    local name, suffix = stem .. ".md", 2
    while names[name] do
        name = stem .. "-" .. suffix .. ".md"
        suffix = suffix + 1
    end
    return name
end

local function search(notes, create)
    local names = {}
    for _, note in ipairs(notes) do
        note.folder = note.name:match("^(.*/)") or ""
        note.filename = normalize(vim.fs.basename(note.name))
        names[normalize(note.name)] = true
        note.text = vim.tbl_map(normalize, note.lines)
    end
    return function(input)
        local url = input:match("^%a[%w+.-]*://")
        local folder, title
        if not url then folder, title = input:match("^(.*[/])(.*)$") end
        folder, title = folder or "", vim.trim(title or input)
        if folder:match("^/") or folder:find("//", 1, true) or not visible(folder) then return {} end
        local query = normalize(title)
        local inbox = folder == "" and (query == "inbox" or query == "inbox.md")
        local target = inbox and "" or (folder == "" and "unsorted/" or folder)
        local can_create = create and not url and query ~= "" and not paths.reserved(target)
        local exact, titles, matches = {}, {}, {}
        for _, note in ipairs(notes) do
            if not vim.startswith(note.folder, folder) then goto continue end
            if note.key == query or note.filename == query or note.filename == query .. ".md" then
                if note.folder == target then can_create = false end
                table.insert(exact, note)
            elseif note.key:find(query, 1, true) or note.filename:find(query, 1, true) then
                table.insert(titles, note)
            else
                for i, text in ipairs(note.text) do
                    if text:find(query, 1, true) then
                        local label = note.label .. "  ·  " .. vim.trim(note.lines[i])
                        table.insert(matches, { name = note.name, title = note.title, label = label, row = i })
                        break
                    end
                end
            end
            ::continue::
        end
        local results = vim.list_extend(exact, titles)
        vim.list_extend(results, matches)
        if can_create then
            local name = inbox and "inbox.md" or new_name(target, query, names)
            table.insert(results, { name = name, title = title, label = "+ " .. title .. "  ·  " .. name, new = true })
        end
        return results
    end
end

local function prepare_folder(name, create)
    local path = root
    for part in name:gmatch("([^/]+)/") do
        if part:sub(1, 1) == "." then return false end
        path = vim.fs.joinpath(path, part)
        local stat = vim.uv.fs_lstat(path)
        if not stat and create then
            if not vim.uv.fs_mkdir(path, 448) then return false end
        elseif not stat or stat.type ~= "directory" then
            return false
        end
    end
    return true
end

local function open(note, action)
    if api.nvim_win_get_config(0).relative ~= "" then return end
    local path = vim.fs.joinpath(root, note.name)
    if note.new and paths.reserved(note.name) and note.name ~= "inbox.md" then
        return vim.notify("Reserved: " .. note.name, vim.log.levels.WARN)
    end
    if not prepare_folder(note.name, note.new) then
        return vim.notify("Cannot access folder: " .. vim.fs.dirname(note.name), vim.log.levels.WARN)
    end
    local stat = vim.uv.fs_lstat(path)
    local existing = vim.fn.bufnr(path)
    if note.new and (stat or existing ~= -1) then
        return vim.notify("Already exists: " .. note.name, vim.log.levels.WARN)
    end
    if not note.new and (not stat or stat.type ~= "file") and not (existing > 0 and vim.bo[existing].modified) then
        return vim.notify("Cannot open note: " .. note.name, vim.log.levels.WARN)
    end
    if existing > 0 and api.nvim_buf_is_loaded(existing) and not vim.bo[existing].modified then
        vim.cmd("checktime " .. existing)
    end
    vim.cmd("normal! m'")
    local buf = vim.fn.bufadd(vim.fn.fnamemodify(path, ":."))
    require("tabs").open(buf, action)
    vim.bo.buflisted = true
    if note.new then
        -- Another process can create the file between the existence check and BufReadPost.
        if vim.b.disk_version ~= "missing" then
            return vim.notify("Cannot create note: " .. note.name, vim.log.levels.WARN)
        end
        api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. note.title, "", "" })
        api.nvim_win_set_cursor(0, { 3, 0 })
        require("autosave").save()
    elseif note.row then
        api.nvim_win_set_cursor(0, { math.min(note.row, api.nvim_buf_line_count(0)), 0 })
        vim.cmd("normal! zz")
    end
end

local function find()
    picker("notes", search(read_notes(), true), open)
end

local function insert_link()
    picker("link", search(read_notes(), false), function(note)
        local label = note.title:gsub("([%[%]\\])", "\\%1")
        local relative = paths.relative(paths.current(), note.name)
        local link = "[" .. label .. "](" .. vim.uri_encode(relative, "rfc3986") .. ")"
        api.nvim_put({ link }, "c", true, true)
    end)
end

local function backlinks()
    local name = paths.current()
    local items = {}
    for _, note in ipairs(read_notes()) do
        if note.name ~= name then
            for _, link in ipairs(links.parse(note.lines, note.name)) do
                if link.name == name then
                    local text = vim.trim(note.lines[link.row])
                    local label = note.label .. "  ·  " .. text
                    table.insert(items, { name = note.name, row = link.row, label = label })
                end
            end
        end
    end
    picker("backlinks", function(query)
        return vim.tbl_filter(function(item)
            return normalize(item.label):find(normalize(query), 1, true) ~= nil
        end, items)
    end, open)
end

local function follow()
    local row, col = unpack(api.nvim_win_get_cursor(0))
    for _, link in ipairs(links.parse(api.nvim_buf_get_lines(0, 0, -1, false), paths.current())) do
        if link.row == row and link.first <= col and col < link.last then
            local path = vim.fs.joinpath(root, link.name)
            if vim.fn.filereadable(path) == 0 and vim.fn.bufloaded(path) == 0 then
                return vim.notify("Missing note: " .. link.name, vim.log.levels.WARN)
            end
            return open({ name = link.name })
        end
    end
    vim.cmd.normal({ args = { vim.v.count1 .. "+" }, bang = true })
end

api.nvim_create_autocmd("FileType", {
    pattern = "markdown",
    callback = function(event)
        local opts = { buffer = event.buf }
        vim.keymap.set("n", "<Space>f", find, { buffer = event.buf, desc = "Find or create a note" })
        vim.keymap.set("n", "<Space>l", insert_link, { buffer = event.buf, desc = "Insert link" })
        vim.keymap.set("n", "<Space>b", backlinks, { buffer = event.buf, desc = "Backlinks" })
        vim.keymap.set("n", "<CR>", follow, opts)
    end,
})

return { open = open }
