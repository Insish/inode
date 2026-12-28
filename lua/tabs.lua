local api = vim.api
local layout = require("layout")
local session = require("session")
local root = require("paths").root
local M = {}
local tabs = {}
local recent = {}
local active, previous

local function recent_tabs()
    local items = vim.list_slice(tabs)
    table.sort(items, function(a, b) return (recent[a] or 0) > (recent[b] or 0) end)
    return items
end

local function index(buf)
    for i, id in ipairs(tabs) do
        if id == buf then return i end
    end
end

local function forget(buf)
    local i = index(buf)
    if i then
        table.remove(tabs, i)
        vim.o.showtabline = #tabs > 1 and 2 or 0
    end
    recent[buf] = nil
end

local function track()
    local buf = api.nvim_get_current_buf()
    if vim.bo[buf].buftype ~= "" or not vim.tbl_contains(layout.editors(), api.nvim_get_current_win()) then return end
    session.restore_cursor(buf)
    if active ~= buf then
        previous, active = active, buf
        recent[buf] = vim.uv.hrtime()
    end
    if not index(buf) and (api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified) then
        table.insert(tabs, buf)
    end
    vim.o.showtabline = #tabs > 1 and 2 or 0
    vim.cmd.redrawtabline()
end

function M.line()
    local items, names, counts = {}, {}, {}
    for _, buf in ipairs(tabs) do
        local name = vim.fs.basename(api.nvim_buf_get_name(buf))
        if name == "" then name = "[No Name]" end
        names[buf] = name
        counts[name] = (counts[name] or 0) + 1
    end
    for _, buf in ipairs(tabs) do
        local name = names[buf]
        if counts[name] > 1 and api.nvim_buf_get_name(buf) ~= "" then
            name = vim.fs.relpath(root, api.nvim_buf_get_name(buf)) or name
        end
        local hl = buf == active and "TabLineSel" or "TabLine"
        local label = name:gsub("%%", "%%%%") .. (vim.bo[buf].modified and "[+]" or "")
        table.insert(items, "%#" .. hl .. "#%" .. buf .. "@v:lua.inode_tab@ " .. label .. " %T")
    end
    return table.concat(items) .. "%#TabLineFill#%="
end

local function visible(buf)
    for _, win in ipairs(layout.editors()) do
        if api.nvim_win_get_buf(win) == buf then return win end
    end
end

local function editor()
    if api.nvim_win_get_config(0).relative ~= "" then return false end
    local tree = vim.t.tree_win
    if tree and api.nvim_get_current_win() == tree then
        api.nvim_set_current_win(vim.w[tree].note_win)
    end
    return true
end

local function beside(buf)
    local windows = layout.editors()
    if #windows == 1 then
        vim.cmd("rightbelow vsplit")
    else
        api.nvim_set_current_win(windows[1] == api.nvim_get_current_win() and windows[2] or windows[1])
    end
    vim.cmd.buffer(buf)
    layout.center()
end

function M.open(buf, action)
    if not editor() then return end
    local win = visible(buf)
    if win then
        api.nvim_set_current_win(win)
    elseif action == "split" and index(active) then
        beside(buf)
    else
        local old = api.nvim_get_current_buf()
        local replace = not action and not index(buf) and not vim.bo[old].modified and index(old)
        vim.cmd.buffer(buf)
        if replace then
            local added = index(buf)
            if added then table.remove(tabs, added) end
            recent[old] = nil
            tabs[replace] = buf
        end
    end
    track()
end

local function cycle(step)
    if #tabs < 2 then return end
    M.open(tabs[((index(active) or 1) - 1 + step) % #tabs + 1], "tab")
end

local function split()
    if not editor() then return end
    local windows = layout.editors()
    if #windows > 1 then
        for _, win in ipairs(windows) do
            if win ~= api.nvim_get_current_win() then api.nvim_win_close(win, false) end
        end
        layout.center()
    elseif #tabs > 1 and index(active) then
        local right = active
        local left = index(previous) and previous or tabs[(index(active) - 2) % #tabs + 1]
        vim.cmd.buffer(left)
        beside(right)
    else
        vim.notify("Open another note with Space f and Enter")
    end
end

local function close()
    if not editor() then return end
    local buf = api.nvim_get_current_buf()
    local i = index(buf)
    if not i then return end
    require("autosave").save()
    if vim.bo[buf].modified then
        return vim.notify("Unsaved changes. Save with :w before closing.", vim.log.levels.WARN)
    end
    local windows = layout.editors()
    if #windows > 1 then
        api.nvim_win_close(0, false)
        layout.center()
    elseif #tabs > 1 then
        vim.cmd.buffer(tabs[i + 1] or tabs[i - 1])
    else
        vim.cmd.enew()
    end
    forget(buf)
    track()
end

function M.remove(deleted)
    local origin = api.nvim_get_current_win()
    -- Exclude hidden notes in the same deleted folder from the replacement tabs.
    for buf in pairs(deleted) do
        if not visible(buf) then forget(buf) end
    end
    for _, win in ipairs(layout.editors()) do
        if deleted[api.nvim_win_get_buf(win)] then
            api.nvim_set_current_win(win)
            close()
        end
    end
    if api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
    for buf in pairs(deleted) do
        if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, {}) end
    end
end

local function move(step)
    local wins = layout.editors()
    if vim.t.tree_win then table.insert(wins, 1, vim.t.tree_win) end
    for i, win in ipairs(wins) do
        if win == api.nvim_get_current_win() and wins[i + step] then
            return api.nvim_set_current_win(wins[i + step])
        end
    end
end

vim.o.hidden = true
api.nvim_create_autocmd("VimEnter", {
    once = true,
    nested = true,
    callback = function()
        if #tabs > 0 or vim.fn.argc() ~= 0 or vim.bo.modified or vim.bo.buftype ~= "" or api.nvim_buf_get_name(0) ~= "" then
            return
        end
        local panes = session.restore(tabs, recent)
        local ordered = recent_tabs()
        if panes[1] and panes[2] then
            M.open(panes[1], "tab")
            M.open(panes[2], "split")
        end
        if ordered[1] then
            M.open(ordered[1], "tab")
            previous = ordered[2]
            for i, buf in ipairs(ordered) do recent[buf] = -i end
        else
            local missing = not vim.uv.fs_lstat(vim.fs.joinpath(root, "inbox.md"))
            require("notes").open({ name = "inbox.md", new = missing }, "tab")
        end
        api.nvim_create_autocmd("VimLeavePre", {
            callback = function()
                local ok, err = pcall(session.save, tabs, recent_tabs())
                if not ok then vim.notify("Could not save tabs: " .. err, vim.log.levels.WARN) end
            end,
        })
    end,
})
if vim.env.KITTY_WINDOW_ID and api.nvim_ui_send then
    -- Kitty routes Ctrl+Tab to inode only while this terminal variable is set.
    api.nvim_create_autocmd({ "VimEnter", "VimResume" }, {
        callback = function() api.nvim_ui_send("\027]1337;SetUserVar=inode=MQ==\007") end,
    })
    api.nvim_create_autocmd({ "VimLeavePre", "VimSuspend" }, {
        callback = function() api.nvim_ui_send("\027]1337;SetUserVar=inode\007") end,
    })
end
_G.inode_tab = function(buf) M.open(buf, "tab") end
vim.o.tabline = "%!v:lua.require'tabs'.line()"
api.nvim_create_autocmd({ "BufEnter", "WinEnter", "BufWritePost" }, { callback = track })
api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    callback = function(event)
        if not index(event.buf) and vim.bo[event.buf].modified then track() end
    end,
})
api.nvim_create_autocmd("BufDelete", { callback = function(event) forget(event.buf) end })
api.nvim_create_autocmd("WinClosed", {
    callback = function(event)
        if vim.tbl_contains(layout.editors(), tonumber(event.match)) then
            vim.schedule(function()
                if vim.v.exiting == vim.NIL then layout.center() end
            end)
        end
    end,
})

vim.keymap.set("n", "<C-h>", function() move(-1) end)
vim.keymap.set("n", "<C-l>", function() move(1) end)
vim.keymap.set("n", "<C-w>", close, { nowait = true })
vim.keymap.set("n", "<Space>v", split, { desc = "Toggle side by side" })
vim.keymap.set({ "n", "i" }, "<C-Tab>", function()
    if api.nvim_win_get_config(0).relative ~= "" then return end
    require("switcher")(recent_tabs(), function(buf) M.open(buf, "tab") end)
end)
vim.keymap.set("n", "gt", function() cycle(1) end)
vim.keymap.set("n", "gT", function() cycle(-1) end)

return M
