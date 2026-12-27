local M = {}
local paths = require("paths")
local query = vim.treesitter.query.parse("markdown_inline", "(inline_link (link_destination) @path) @link")
local destinations = vim.treesitter.query.parse("markdown_inline", "(link_destination) @path")

function M.relocate(lines, before, after, relocate)
    local source = table.concat(lines, "\n")
    if not source:find("]", 1, true) then return end
    local parser = vim.treesitter.get_string_parser(source, "markdown")
    parser:parse(true)
    local edits = {}
    parser:for_each_tree(function(tree, lang)
        if lang:lang() ~= "markdown_inline" then return end
        for _, node in destinations:iter_captures(tree:root(), source) do
            local text = vim.treesitter.get_node_text(node, source)
            local bare = text:gsub("^<(.*)>$", "%1")
            local name, suffix = bare:match("^([^?#]*)(.*)$")
            name = vim.uri_decode(name)
            if name == "" or name:match("^[/~]") or name:find(":") then goto continue end
            local path = vim.fs.joinpath(paths.root, vim.fs.dirname(before), name)
            local target = vim.fs.relpath(paths.root, path)
            if target then
                local old = paths.relative(before, target)
                local new = paths.relative(after, relocate(target))
                if new ~= old then
                    local _, _, first, _, _, last = node:range(true)
                    local replacement = vim.uri_encode(new, "rfc3986") .. suffix
                    if text ~= bare then replacement = "<" .. replacement .. ">" end
                    table.insert(edits, { first = first, last = last, text = replacement })
                end
            end
            ::continue::
        end
    end)
    parser:destroy()
    if #edits == 0 then return end
    table.sort(edits, function(a, b) return a.first > b.first end)
    for _, edit in ipairs(edits) do
        source = source:sub(1, edit.first) .. edit.text .. source:sub(edit.last + 1)
    end
    return source
end

function M.parse(lines, filename)
    local source = table.concat(lines, "\n")
    if not source:find("]", 1, true) then return {} end
    local parser = vim.treesitter.get_string_parser(source, "markdown")
    local links = {}
    parser:parse(true)
    parser:for_each_tree(function(tree, lang)
        if lang:lang() ~= "markdown_inline" then return end
        for _, match in query:iter_matches(tree:root(), source) do
            local path = vim.treesitter.get_node_text(match[1][1], source)
            local name = vim.uri_decode(path:gsub("^<(.*)>$", "%1"):match("^[^#]*")):gsub("^%./", "")
            local row, first, last_row, last = match[2][1]:range()
            if row == last_row and name:match("%.md$") and not name:match("^[/~]") and not name:find(":") then
                local path = vim.fs.joinpath(paths.root, vim.fs.dirname(filename), name)
                local target = vim.fs.relpath(paths.root, path)
                if target then
                    table.insert(links, { name = target, row = row + 1, first = first, last = last })
                end
            end
        end
    end)
    parser:destroy()
    return links
end

return M
