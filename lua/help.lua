local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("inode-help")

local function context()
    if vim.bo.filetype == "inode-tree" then
        return "explorer", {
            "j / k|move down / up", "enter|open note or toggle folder",
            "space f|find or create note",
            "shift-enter|open side by side", "a|new note", "A|new folder",
            "r|rename", "m|move", "d|move to trash", "y|copy relative path",
            "R|refresh", "ctrl-l|focus editor", "q|close explorer",
        }
    end
    if vim.b.picker == "tabs" then
        return "tabs", {
            "ctrl-tab / j|next tab", "k / up|previous tab",
            "enter|open selection", "esc|cancel",
        }
    end
    if vim.b.picker then
        local link = vim.b.picker == "link"
        local rows = { "tab / ctrl-n / down|next result", "shift-tab / ctrl-p / up|previous result",
            link and "enter|insert link" or "enter|open selection" }
        if not link then table.insert(rows, "shift-enter|open side by side") end
        if vim.b.picker == "notes" then
            table.insert(rows, "folder/|search inside folder")
            table.insert(rows, "folder/name|find or create note")
        end
        table.insert(rows, "esc|cancel")
        return vim.b.picker, rows
    end
    if api.nvim_get_current_line():match("!%[.-%]%(") then
        local rows = { "space p|paste image", ":Image path|insert image file" }
        if require("images").current() then
            table.insert(rows, 1, "enter|view fullscreen")
            table.insert(rows, 1, "=|zoom in")
            table.insert(rows, 2, "-|zoom out")
        end
        return "image", rows
    end
    return "editor", {
        "enter (insert)|continue or end list", "space x|toggle checkbox",
        "select + space b|bold", "select + space i|italic",
        "select + space c|inline code", "select + space l|link to clipboard URL",
        "space f|find or create note", "space e|toggle explorer",
        "space p|paste image", "space l|insert link", "space b|backlinks",
        "enter|follow link", "ctrl-tab|recent tabs", "gt / gT|next / previous tab",
        "ctrl-w|close tab", "space v|toggle side by side", "ctrl-h / ctrl-l|focus left / right",
        ":w|save note", ":wa|save all", ":q|quit window",
    }
end

function M.show()
    local source = api.nvim_get_current_buf()
    local origin = api.nvim_get_current_win()
    local title, rows = context()
    local lines = {}
    local key_width = 17
    for _, row in ipairs(rows) do
        key_width = math.max(key_width, row:find("|", 1, true) + 1)
    end
    for i, row in ipairs(rows) do
        local key, action = row:match("^(.-)|(.*)$")
        lines[i] = "  " .. key .. string.rep(" ", key_width - #key) .. action
    end
    local width = math.max(1, math.min(31 + key_width, vim.o.columns - 4))
    local height = math.max(1, math.min(#lines, vim.o.lines - 5))
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].filetype = "inode-help"
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    for i = 0, #lines - 1 do
        api.nvim_buf_set_extmark(buf, ns, i, 0, { end_col = 2 + key_width, hl_group = "Directory" })
    end
    local insert = vim.fn.mode() == "i"
    local cursor = api.nvim_win_get_cursor(0)
    if insert then vim.cmd.stopinsert() end
    vim.b[source].showing_help = true
    local win = api.nvim_open_win(buf, true, {
        relative = "editor", width = width, height = height, zindex = 90,
        row = math.floor((vim.o.lines - height - 2) / 2),
        col = math.floor((vim.o.columns - width - 2) / 2),
        border = "rounded", style = "minimal", title = " " .. title .. " ",
        footer = " ? / esc close ", footer_pos = "right",
    })
    vim.b[source].showing_help = nil
    local function close()
        if not api.nvim_win_is_valid(win) then return end
        local focused = api.nvim_get_current_win() == win
        api.nvim_win_close(win, true)
        if focused and api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
        if insert and api.nvim_get_current_buf() == source then
            if cursor[2] >= #api.nvim_get_current_line() then
                vim.cmd("startinsert!")
            else
                api.nvim_win_set_cursor(0, cursor)
                vim.cmd.startinsert()
            end
        end
    end
    for _, key in ipairs({ "?", "<Esc>", "q", "<F1>" }) do
        vim.keymap.set({ "n", "i" }, key, close, { buffer = buf, nowait = true })
    end
    api.nvim_create_autocmd("WinLeave", {
        buffer = buf, once = true, callback = function() vim.schedule(close) end,
    })
end

vim.keymap.set("n", "?", M.show, { desc = "Show shortcuts" })
return M
