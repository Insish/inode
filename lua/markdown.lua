local query = vim.treesitter.query

-- Runtime conceal rules are additive, so an extension alone cannot undo them.
local function highlights(lang, edit)
    local sections = {}
    for _, path in ipairs(query.get_files(lang, "highlights")) do
        local source = table.concat(vim.fn.readfile(path), "\n")
        table.insert(sections, (source:gsub("%b()", edit)))
    end
    query.set(lang, "highlights", table.concat(sections, "\n"))
end

highlights("markdown", function(rule)
    if rule:match("^%(fenced_code_block%s") and rule:find("conceal_lines", 1, true) then
        return ""
    end
end)

highlights("markdown_inline", function(rule)
    if rule:match("^%(shortcut_link%s") and rule:find("conceal", 1, true) then
        return [[
((shortcut_link ["[" "]"] @markup.link) @_link
  (#not-any-of? @_link "[x]" "[X]" "[ ]" "[]")
  (#set! @markup.link conceal ""))

((shortcut_link) @normal
  (#any-of? @normal "[x]" "[X]" "[ ]" "[]")
  (#set! priority 110))
]]
    end
end)

vim.api.nvim_create_autocmd("BufEnter", {
    callback = function(event)
        if vim.bo.buftype ~= "" then
            return
        end

        if event.file == "" and vim.bo.filetype == "" then
            vim.bo.filetype = "markdown"
        end

        vim.wo.conceallevel = vim.bo.filetype == "markdown" and 2 or 0
    end,
})
