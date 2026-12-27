local api = vim.api
local root = require("paths").root

-- Neovim discards modifier release events from the terminal.
local function control_state()
    if vim.env.XDG_SESSION_TYPE ~= "x11" or not vim.env.DISPLAY then return end
    local ffi = require("ffi")
    ffi.cdef[[
        typedef struct {
            unsigned char group, locked_group;
            unsigned short base_group, latched_group;
            unsigned char mods, base_mods, latched_mods, locked_mods, compat_state;
            unsigned char grab_mods, compat_grab_mods, lookup_mods, compat_lookup_mods;
            unsigned short ptr_buttons;
        } InodeXkbState;
        void *XOpenDisplay(const char *);
        int XCloseDisplay(void *);
        int XkbGetState(void *, unsigned int, InodeXkbState *);
    ]]
    local x = ffi.load("X11")
    local display = x.XOpenDisplay(nil)
    if display == nil then return end
    local state = ffi.new("InodeXkbState")
    local function held()
        if x.XkbGetState(display, 0x100, state) ~= 0 then return nil end
        return bit.band(state.mods, 4) ~= 0
    end
    return held, function() x.XCloseDisplay(display) end
end

local function switch(items, choose)
    if #items < 2 then return end
    local lines, width = {}, 36
    for _, id in ipairs(items) do
        local name = api.nvim_buf_get_name(id)
        local path = name == "" and "[No Name]" or vim.fs.relpath(root, name) or name
        local line = "  " .. path .. (vim.bo[id].modified and " [+]" or "")
        table.insert(lines, line)
        width = math.max(width, vim.fn.strdisplaywidth(line) + 4)
    end
    width = math.max(1, math.min(width, vim.o.columns - 6))
    local height = math.max(1, math.min(#items, 10, vim.o.lines - 6))
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.b[buf].picker = "tabs"
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    local win = api.nvim_open_win(buf, true, {
        relative = "editor", width = width, height = height,
        row = math.max(0, math.floor((vim.o.lines - height - 3) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
        style = "minimal", border = "rounded", title = " tabs ",
    })
    vim.wo[win].wrap = false
    vim.wo[win].cursorline = true
    vim.wo[win].cursorlineopt = "line"
    vim.wo[win].winhighlight = "CursorLine:PmenuSel"
    api.nvim_win_set_cursor(win, { 2, 0 })

    local ok, held, release = pcall(control_state)
    local function finish(accept)
        if not api.nvim_win_is_valid(win) then return end
        local id = items[api.nvim_win_get_cursor(win)[1]]
        api.nvim_win_close(win, true)
        if accept and api.nvim_buf_is_valid(id) then choose(id) end
    end
    local function move(step)
        local row = api.nvim_win_get_cursor(win)[1]
        api.nvim_win_set_cursor(win, { (row - 1 + step) % #items + 1, 0 })
    end
    local function bind(keys, action)
        for _, key in ipairs(keys) do
            vim.keymap.set({ "n", "i" }, key, action, { buffer = buf, nowait = true })
        end
    end
    bind({ "<C-Tab>", "<Tab>", "<Down>", "j" }, function() move(1) end)
    bind({ "<Up>", "k" }, function() move(-1) end)
    bind({ "<Esc>", "<C-Esc>", "<C-c>" }, function() finish(false) end)
    bind({ "<CR>", "<2-LeftMouse>" }, function() finish(true) end)
    api.nvim_create_autocmd("WinLeave", {
        buffer = buf,
        callback = function()
            if not vim.b[buf].showing_help then vim.schedule(function() finish(false) end) end
        end,
    })
    if ok and held then
        api.nvim_create_autocmd("WinClosed", { pattern = tostring(win), once = true, callback = release })
        local function poll()
            if not api.nvim_win_is_valid(win) or api.nvim_get_current_win() ~= win then return end
            local down = held()
            if down then
                vim.defer_fn(poll, 25)
            elseif down == false then
                finish(true)
            end
        end
        poll()
    end
end

return switch
