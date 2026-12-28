local api = vim.api
local paths = require("paths")
local layout = require("layout")
local notes = require("notes")
local files = require("files")
local ns = api.nvim_create_namespace("inode-tree")

local function children(dir)
    local entries = {}
    for name, kind in vim.fs.dir(vim.fs.joinpath(paths.root, dir)) do
        local folder = kind == "directory"
        if not name:match("^%.") and not name:find("[\r\n]") and
            (folder or (kind == "file" and name:match("%.md$"))) then
            table.insert(entries, { name = name, folder = folder, path = dir .. name })
        end
    end
    table.sort(entries, function(a, b)
        if a.folder ~= b.folder then return a.folder end
        return a.name < b.name
    end)
    return entries
end

local function toggle()
    if vim.t.tree_win then
        local tree = vim.t.tree_win
        local editor = vim.w[tree].note_win
        if api.nvim_get_current_win() == tree and api.nvim_win_is_valid(editor) then
            api.nvim_set_current_win(editor)
        end
        api.nvim_win_close(tree, true)
        return
    end
    if vim.bo.buftype ~= "" then return end
    local editor = api.nvim_get_current_win()
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].filetype = "inode-tree"
    local win = api.nvim_open_win(buf, true, {
        split = "left", win = -1, width = layout.tree_width(), style = "minimal",
    })
    vim.t.tree_win = win
    vim.w[win].note_win = editor
    vim.wo[win].winfixwidth = true
    vim.wo[win].cursorline = true
    vim.wo[win].wrap = false
    layout.center()

    local expanded, rows = {}, {}
    local function update_path()
        local entry = rows[api.nvim_win_get_cursor(win)[1]]
        vim.b[buf].tree_path = entry and (entry.path .. (entry.folder and "/" or "")) or ""
    end
    api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = update_path })

    local function draw(selected)
        local lines, cursor = {}, 1
        rows = {}
        local function visit(dir, indent)
            for _, entry in ipairs(children(dir)) do
                local open = expanded[entry.path]
                local icon = entry.folder and (open and "▾ " or "▸ ") or "  "
                table.insert(lines, indent .. icon .. entry.name)
                table.insert(rows, entry)
                if entry.path == selected then cursor = #rows end
                if entry.folder and open then visit(entry.path .. "/", indent .. "  ") end
            end
        end
        visit("", "")
        vim.bo[buf].modifiable = true
        api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].modifiable = false
        api.nvim_buf_clear_namespace(buf, ns, 0, -1)
        for i, entry in ipairs(rows) do
            if entry.folder then
                api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #lines[i], hl_group = "Directory" })
            end
        end
        api.nvim_win_set_cursor(win, { cursor, 0 })
        update_path()
    end

    local function follow()
        local path = api.nvim_win_call(editor, paths.current)
        for slash in path:gmatch("()/") do
            expanded[path:sub(1, slash - 1)] = true
        end
        draw(path)
    end
    local function select_entry(action)
        local entry = rows[api.nvim_win_get_cursor(win)[1]]
        if not entry then return end
        local path = vim.fs.joinpath(paths.root, entry.path)
        local stat = vim.uv.fs_lstat(path)
        if not stat or vim.uv.fs_realpath(path) ~= path then return draw() end
        if entry.folder then
            expanded[entry.path] = not expanded[entry.path]
            draw(entry.path)
        elseif stat.type == "file" and api.nvim_win_is_valid(editor) then
            api.nvim_set_current_win(editor)
            notes.open({ name = entry.path }, action)
        end
    end
    local opts = { buffer = buf }
    for _, key in ipairs({ "a", "A", "r", "m", "d", "y" }) do
        vim.keymap.set("n", key, function()
            local entry = rows[api.nvim_win_get_cursor(win)[1]]
            local ok, path, open = pcall(files.run, key, entry)
            if not ok then return vim.notify(path, vim.log.levels.WARN) end
            if not path then return end
            for slash in path:gmatch("()/") do
                expanded[path:sub(1, slash - 1)] = true
            end
            draw(path)
            if open then select_entry("tab") end
        end, opts)
    end
    for _, key in ipairs({ "<CR>", "<2-LeftMouse>" }) do
        vim.keymap.set("n", key, function() select_entry("tab") end, opts)
    end
    vim.keymap.set("n", "<S-CR>", function() select_entry("split") end, opts)
    vim.keymap.set("n", "q", toggle, opts)
    vim.keymap.set("n", "R", follow, opts)
    local external = api.nvim_create_autocmd("User", {
        pattern = "InodeFilesChanged",
        callback = function(event)
            if not api.nvim_win_is_valid(win) then return true end
            local entry = rows[api.nvim_win_get_cursor(win)[1]]
            local selected = entry and entry.path
            local moved = selected and event.data[selected]
            if moved then
                for slash in moved:gmatch("()/") do expanded[moved:sub(1, slash - 1)] = true end
            end
            draw(moved or selected)
        end,
    })
    for _, key in ipairs({ "gf", "gF" }) do
        vim.keymap.set("n", key, "<Nop>", opts)
    end
    local refresh = api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufWritePost" }, {
        callback = function(event)
            if event.event == "BufWritePost" and vim.b[event.buf].autosaving then return end
            local current = api.nvim_get_current_win()
            if vim.t.tree_win == win and vim.tbl_contains(layout.editors(), current) then
                editor = current
                vim.w[win].note_win = editor
                follow()
            end
        end,
    })
    local tab = api.nvim_get_current_tabpage()
    api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(win),
        once = true,
        callback = function()
            api.nvim_del_autocmd(refresh)
            api.nvim_del_autocmd(external)
            vim.t[tab].tree_win = nil
            vim.schedule(function()
                if api.nvim_get_current_tabpage() ~= tab or vim.v.exiting ~= vim.NIL then return end
                if api.nvim_get_current_win() == vim.t.left_margin and api.nvim_win_is_valid(editor) then
                    api.nvim_set_current_win(editor)
                end
                layout.center()
            end)
        end,
    })
    follow()
end

vim.keymap.set("n", "<Space>e", toggle, { desc = "Explorer" })
