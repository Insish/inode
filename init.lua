vim.opt.runtimepath:prepend(vim.fn.expand("<sfile>:p:h"))
vim.opt.shortmess:append("I")
vim.opt.backupdir:remove(".")
vim.g.mapleader = " "

vim.o.langremap = false
vim.o.langmap = table.concat({
    "йцукенгшщзхї;qwertyuiop[]",
    [[ЙЦУКЕНГШЩЗХЇ;QWERTYUIOP{}]],
    [[фівапролджєґ;asdfghjkl\;'\\]],
    [[ФІВАПРОЛДЖЄҐ;ASDFGHJKL:\"\|]],
    [[ячсмитьбю;zxcvbnm\,.]],
    [[ЯЧСМИТЬБЮ;ZXCVBNM<>]],
}, ",")

require("theme")
require("layout")
require("statusline")
require("markdown")
require("editing")
require("autosave")
require("tabs")
require("images")
require("notes")
require("tree")
require("watch")
require("help")

local hints = require("plugins")("which-key")
if hints then
    hints.setup({
        preset = "helix",
        triggers = { { "<leader>", mode = "nx" } },
    })
end
