local api = vim.api
local ns = api.nvim_create_namespace("inode-picker")
local cells = vim.fn.strdisplaywidth
local part = vim.fn.strcharpart

local function take(text, width)
    if width <= 0 then return "", text end
    if cells(text) <= width then return text, "" end
    local lo, hi = 0, vim.fn.strchars(text)
    while lo + 1 < hi do
        local mid = math.floor((lo + hi) / 2)
        if cells(part(text, 0, mid)) <= width then lo = mid else hi = mid end
    end
    return part(text, 0, lo), part(text, lo)
end

local function clip(text, width)
    if width <= 0 then return "" end
    if cells(text) <= width then return text end
    return take(text, width - 1) .. "…"
end

local function pad(text, width)
    local value = clip(text, width)
    return value .. string.rep(" ", math.max(0, width - cells(value)))
end

local function folder_name(item, scope)
    return (item.name:match("^(.*/)") or ""):sub(#scope + 1)
end

local function result(item, scope, width, folder_width, selected, limit)
    local folder = folder_name(item, scope)
    local name = item.title:gsub("%s+", " ")
    local prefix = item.new and "+ " or "  "
    local gap = folder_width > 0 and 3 or 0
    local available = width - folder_width - gap - 3
    local rows = {}
    repeat
        local label, path = name, folder
        name, folder = "", ""
        if selected and #rows + 1 < limit and available >= 2 then
            label, name = take(label, available)
            path, folder = take(path, folder_width)
        end
        table.insert(rows, {
            { prefix .. pad(label, available) .. string.rep(" ", gap), selected and "PmenuSel" or "NormalFloat" },
            { pad(path, folder_width) .. " ", selected and "PmenuSel" or "Comment" },
        })
        prefix = "  "
    until name == "" and folder == ""
    return rows
end

local function preview(item, width, radius)
    local rows = {}
    local last = math.min(#item.lines, item.row + radius)
    local digits = #tostring(last)
    for i = math.max(1, item.row - radius), last do
        local line = item.lines[i]:gsub("\t", " ")
        local number = string.rep(" ", digits - #tostring(i)) .. i .. "  "
        local hit = i == item.row
        local row = { { number, hit and "Title" or "LineNr" } }
        local room = width - cells(number)
        if hit and item.offset then
            local before = part(line, 0, item.offset)
            local match = part(line, item.offset, item.length)
            local after = part(line, item.offset + item.length)
            if cells(before .. match) > room then
                before = "…" .. part(before, math.max(0, item.offset - math.floor(room / 4)))
            end
            table.insert(row, { before, "NormalFloat" })
            table.insert(row, { clip(match, room - cells(before)), "Search" })
            table.insert(row, { clip(after, room - cells(before .. match)), "NormalFloat" })
        else
            table.insert(row, { clip(line, room), hit and "NormalFloat" or "Comment" })
        end
        table.insert(rows, row)
    end
    return rows
end

local function dimensions()
    local width = math.min(110, math.max(44, math.floor(vim.o.columns * 0.65)), vim.o.columns - 4)
    local height = math.min(math.floor(vim.o.lines * 0.7), vim.o.lines - 4)
    return math.max(1, width), math.max(2, height)
end

local function open(title, find, choose)
    local origin = api.nvim_get_current_win()
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.b[buf].picker = title
    local width, height = dimensions()
    local win = api.nvim_open_win(buf, true, {
        relative = "editor",
        row = math.max(0, math.floor((vim.o.lines - height - 2) / 3)),
        col = math.floor((vim.o.columns - width - 2) / 2),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        title = " " .. title .. " ",
    })
    vim.wo[win].wrap = false

    local query, items, index, scope, longest_folder, longest_name
    local first = 1
    local function refresh(step)
        local input = vim.trim(api.nvim_buf_get_lines(buf, 0, 1, false)[1])
        if input ~= query then
            query, index, first = input, 1, 1
            items, scope = find(input)
            scope = scope or ""
            longest_folder, longest_name = 0, 0
            for _, item in ipairs(items) do
                longest_folder = math.max(longest_folder, cells(folder_name(item, scope)))
                longest_name = math.max(longest_name, cells(item.title))
            end
        end
        if #items > 0 then
            index = (index - 1 + (step or 0)) % #items + 1
        end
        local selected = items[index]
        local width, height = dimensions()
        local divider = { { string.rep("─", width), "FloatBorder" } }
        local rows = height >= 4 and { divider } or {}
        local context = {}
        if selected and selected.row and height >= 5 and width >= 16 then
            context = preview(selected, width, math.min(2, math.floor((height - 5) / 2)))
            table.insert(context, 1, divider)
        end
        local limit = height - 1 - #rows - #context
        local folder_width = math.min(longest_folder, math.floor(width / 3))
        if folder_width > 0 then
            -- Keep the column stable while scrolling through the same results.
            folder_width = math.max(folder_width, width - longest_name - 6)
        end
        local active = selected and result(selected, scope, width, folder_width, true, limit)
        if active then limit = limit - #active + 1 end
        first = math.max(1, math.min(first, index, #items - limit + 1), index - limit + 1)
        for i = first, math.min(first + limit - 1, #items) do
            vim.list_extend(rows, i == index and active or result(items[i], scope, width, folder_width, false, 1))
        end
        if not selected then table.insert(rows, { { "  no matches", "Comment" } }) end
        vim.list_extend(rows, context)
        local count = (#items == 0 and 0 or index) .. "/" .. #items
        local heading = " " .. title .. " "
        api.nvim_win_set_config(win, {
            relative = "editor", width = width, height = #rows + 1,
            row = math.max(0, math.floor((vim.o.lines - height - 2) / 3)),
            col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
            title = heading .. string.rep("─", math.max(0, width - #heading - #count - 2)) .. " " .. count .. " ",
        })
        api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = 1, virt_lines = rows })
        return selected
    end

    local function close()
        if api.nvim_win_is_valid(win) then
            local focused = api.nvim_get_current_win() == win
            vim.cmd.stopinsert()
            api.nvim_win_close(win, true)
            if focused and api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
        end
    end

    local function accept(action)
        local item = refresh()
        if item then
            close()
            choose(item, action)
        end
    end

    local function bind(keys, action)
        for _, key in ipairs(keys) do
            vim.keymap.set({ "i", "n" }, key, action, { buffer = buf })
        end
    end

    bind({ "<Esc>", "<C-c>" }, close)
    vim.keymap.set("i", "?", function()
        if api.nvim_get_current_line() == "" then
            require("help").show()
        else
            api.nvim_feedkeys("?", "in", false)
        end
    end, { buffer = buf })
    vim.keymap.set("i", "<F1>", function() require("help").show() end, { buffer = buf })
    bind({ "<Down>", "<C-n>", "<Tab>" }, function() refresh(1) end)
    bind({ "<Up>", "<C-p>", "<S-Tab>" }, function() refresh(-1) end)
    bind({ "<CR>" }, function() accept("tab") end)
    if title ~= "link" then
        bind({ "<S-CR>" }, function() accept("split") end)
    end
    api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
        buffer = buf,
        callback = function() refresh() end,
    })
    local resize = api.nvim_create_autocmd("VimResized", {
        callback = function() refresh() end,
    })
    api.nvim_create_autocmd("BufWipeout", {
        buffer = buf, once = true, callback = function() api.nvim_del_autocmd(resize) end,
    })
    api.nvim_create_autocmd("WinLeave", {
        buffer = buf,
        callback = function()
            if not vim.b[buf].showing_help then vim.schedule(close) end
        end,
    })

    refresh()
    vim.cmd.startinsert()
end

return open
