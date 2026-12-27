local api = vim.api
local base_width = 80

vim.opt.wrap = true
vim.opt.linebreak = true
vim.opt.laststatus = 3
vim.opt.winminwidth = 0
vim.opt.fillchars:append({ vert = " ", eob = " " })

local function margin(side, width)
    local key = side .. "_margin"
    local win = vim.t[key]
    if win and not api.nvim_win_is_valid(win) then
        win = nil
    end

    if width == 0 then
        if win then
            api.nvim_win_close(win, true)
            vim.t[key] = nil
        end
        return
    end

    -- The split separator occupies one column of the margin.
    if not win then
        local buf = api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = "wipe"
        local tree = vim.t.tree_win
        local beside_tree = side == "left" and tree and api.nvim_win_is_valid(tree) and tree
        win = api.nvim_open_win(buf, false, {
            split = beside_tree and "right" or side,
            win = beside_tree or -1,
            width = math.max(1, width - 1),
            focusable = false,
            style = "minimal",
        })
        vim.t[key] = win
    end
    api.nvim_win_set_width(win, width - 1)
end

local function tree_width()
    return math.min(26, math.floor(vim.o.columns / 3))
end

local function editors()
    local windows = {}
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        local config = api.nvim_win_get_config(win)
        if config.relative == "" and config.focusable and win ~= vim.t.tree_win then
            table.insert(windows, win)
        end
    end
    return windows
end

local function center()
    local tree = vim.t.tree_win
    local sidebar = 0
    if tree and api.nvim_win_is_valid(tree) then
        sidebar = tree_width() + 1
        api.nvim_win_set_width(tree, sidebar - 1)
    end
    local windows = editors()
    for i, win in ipairs(windows) do
        vim.wo[win].fillchars = i < #windows and "vert:│,eob: " or ""
    end
    local extra = math.max(0, vim.o.columns - sidebar - base_width)
    local space = math.floor(extra * 0.7 + 0.5)
    if #windows > 1 then space = 0 end
    local left = math.floor(space / 2)
    margin("left", left)
    margin("right", space - left)
    if #windows > 1 then
        local width = math.floor((vim.o.columns - sidebar + 1) / #windows) - 1
        api.nvim_win_set_width(windows[1], math.max(1, width))
    end
end

api.nvim_create_autocmd({ "VimEnter", "VimResized", "TabEnter" }, { callback = center })

-- Quit counts non-focusable splits as open windows.
api.nvim_create_autocmd("QuitPre", {
    callback = function()
        local tree = vim.t.tree_win
        if tree and tree ~= api.nvim_get_current_win() and vim.fn.winnr("$") == 2 then
            api.nvim_win_close(tree, true)
        end
        if vim.fn.winnr("$") == 1 then
            margin("left", 0)
            margin("right", 0)
            vim.schedule(function()
                if vim.v.exiting == vim.NIL then center() end
            end)
        end
    end,
})

return { center = center, tree_width = tree_width, editors = editors }
