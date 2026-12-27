local api = vim.api
local ns = api.nvim_create_namespace("inode-picker")

local function open(title, find, choose)
    local origin = api.nvim_get_current_win()
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.b[buf].picker = title
    local width = math.max(1, math.min(74, vim.o.columns - 6))
    local height = math.max(2, math.min(10, vim.o.lines - 5))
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

    local query, items, index
    local function refresh(step)
        local input = vim.trim(api.nvim_buf_get_lines(buf, 0, 1, false)[1])
        if input ~= query then
            query, items, index = input, find(input), 1
        end
        local rows = {}
        if #items == 0 then
            rows[1] = { { "  no matches", "Comment" } }
        else
            index = (index - 1 + (step or 0)) % #items + 1
            local first = math.max(1, index - height + 2)
            for i = first, math.min(first + height - 2, #items) do
                local selected = i == index
                local text = (selected and "> " or "  ") .. items[i].label
                table.insert(rows, { { text, selected and "PmenuSel" or "NormalFloat" } })
            end
        end
        api.nvim_buf_set_extmark(buf, ns, 0, 0, { id = 1, virt_lines = rows })
        return items[index]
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
