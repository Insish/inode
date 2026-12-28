-- Only add individual checkouts to keep the main nvim configuration isolated.
return function(name)
    if #vim.api.nvim_get_runtime_file("lua/" .. name .. "/init.lua", false) == 0 then
        local data = vim.env.INODE_DATA_HOME or vim.fs.dirname(vim.fn.stdpath("data"))
        local plugin = vim.fs.joinpath(data, "nvim", "lazy", name .. ".nvim")
        if not vim.uv.fs_stat(plugin) then return end
        vim.opt.runtimepath:append(plugin)
    end
    return require(name)
end
