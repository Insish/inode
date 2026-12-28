local config = vim.env.INODE_CONFIG_HOME or vim.fs.dirname(vim.fn.stdpath("config"))
local palette = vim.fs.joinpath(config, "nvim", "colors", "palette.lua")

local function apply()
    if vim.fn.filereadable(palette) == 1 then
        local ok, err = pcall(dofile, palette)
        if not ok then
            vim.notify(err, vim.log.levels.WARN)
        end
    end
end

vim.opt.termguicolors = true
apply()
vim.api.nvim_create_autocmd("Signal", { pattern = "SIGUSR1", callback = apply })
