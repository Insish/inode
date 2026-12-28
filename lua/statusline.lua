local modes = {
    n = "normal",
    i = "insert",
    R = "replace",
    v = "visual",
    V = "visual line",
    ["\22"] = "visual block",
    c = "command",
    t = "terminal",
}

local function update()
    if vim.bo.filetype == "inode-image" then
        vim.o.statusline = " image %=esc return "
        return
    end
    if vim.bo.filetype == "inode-help" then
        vim.o.statusline = " shortcuts %=esc close "
        return
    end
    if vim.bo.filetype == "inode-tree" then
        vim.o.statusline = " notes/%<%{get(b:, 'tree_path', '')} %=enter open   shift-enter split   q close "
        return
    end
    if vim.b.picker == "tabs" then
        vim.o.statusline = " ctrl-tab next   enter open %=esc cancel "
        return
    end
    if vim.b.picker then
        local action = vim.b.picker == "link" and "insert" or "open   shift-enter split"
        vim.o.statusline = " enter " .. action .. "%=esc cancel "
        return
    end
    local mode = vim.fn.mode()
    vim.o.statusline = " " .. (modes[mode] or mode) .. "  %<%f%m%r"
        .. " %#ErrorMsg#%{get(b:, 'save_error', 0) ? 'autosave stopped' : ''}%*%=%l:%v "
end

vim.opt.showmode = false
vim.api.nvim_create_autocmd("ModeChanged", { callback = update })
-- Closing a picker finishes leaving insert mode after the buffer switch.
vim.api.nvim_create_autocmd("BufEnter", { callback = vim.schedule_wrap(update) })
