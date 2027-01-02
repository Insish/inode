local config = vim.env.INODE_CONFIG_HOME or vim.fs.dirname(vim.fn.stdpath("config"))
local palette = vim.fs.joinpath(config, "nvim", "colors", "palette.lua")

local function markdown_styles()
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    if normal.fg and normal.bg then
        -- Keep emphasis visible when the terminal uses the regular face for bold.
        local target = normal.fg > normal.bg and 255 or 0
        local color = 0
        for _, shift in ipairs({ 16, 8, 0 }) do
            local channel = bit.band(bit.rshift(normal.fg, shift), 255)
            color = color * 256 + math.floor((channel + target) / 2)
        end
        vim.api.nvim_set_hl(0, "@markup.strong.markdown_inline", { fg = color, bold = true })
    end
    local groups = { "Title", "Function", "String", "Type", "Constant", "Statement" }
    for level, group in ipairs(groups) do
        local color = vim.api.nvim_get_hl(0, { name = group, link = false }).fg
        vim.api.nvim_set_hl(0, "@markup.heading." .. level .. ".markdown", {
            fg = color, bold = true, underline = level == 1,
        })
    end
end

local function apply()
    if vim.fn.filereadable(palette) == 1 then
        -- The Neovim colorscheme reads the system palette from XDG_CACHE_HOME.
        local cache = vim.env.XDG_CACHE_HOME
        vim.env.XDG_CACHE_HOME = vim.env.INODE_CACHE_HOME or cache
        local ok, err = pcall(dofile, palette)
        vim.env.XDG_CACHE_HOME = cache
        if not ok then
            vim.notify(err, vim.log.levels.WARN)
        end
    end
    markdown_styles()
end

vim.opt.termguicolors = true
apply()
vim.api.nvim_create_autocmd("Signal", { pattern = "SIGUSR1", callback = apply })
