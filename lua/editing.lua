local api = vim.api

local function in_code()
    local row = api.nvim_win_get_cursor(0)[1] - 1
    local parser = vim.treesitter.get_parser(0, "markdown")
    local tree = parser:parse()[1]
    local node = tree:root():named_descendant_for_range(row, 0, row, 0)
    while node do
        if node:type() == "fenced_code_block" or node:type() == "indented_code_block" then return true end
        node = node:parent()
    end
    return false
end

local function item(line)
    local indent, marker, rest = line:match("^(%s*)([-*+]%s+)(.*)$")
    if not marker then indent, marker, rest = line:match("^(%s*)(%d+[.)]%s+)(.*)$") end
    if not marker then indent, marker, rest = line:match("^%s*"), "", vim.trim(line) end
    local box, text = rest:match("^(%[[ xX]?%]%s+)(.*)$")
    if rest:match("^%[[ xX]?%]$") then box, text = rest, "" end
    if marker ~= "" or box then return indent, marker, box, text or rest end
end

local function newline()
    local line = api.nvim_get_current_line()
    local indent, marker, box, text = item(line)
    if not indent or vim.fn.pumvisible() == 1 or in_code() then return "<CR>" end
    local col = api.nvim_win_get_cursor(0)[2]
    if col < #line - #text then return "<CR>" end
    if text == "" then
        api.nvim_set_current_line("")
        return
    end
    marker = marker:gsub("^%d+", function(n) return tostring(tonumber(n) + 1) end)
    return "<CR>" .. (vim.bo.autoindent and "" or indent) .. marker .. (box and "[ ] " or "")
end

local function toggle()
    local line = api.nvim_get_current_line()
    local indent, marker, box = item(line)
    if not box or in_code() then return end
    local row = api.nvim_win_get_cursor(0)[1] - 1
    local col = #indent + #marker
    local value = box:find("[xX]") and "[ ]" or "[x]"
    api.nvim_buf_set_text(0, row, col, row, col + #vim.trim(box), { value })
end

local styles = { ["**"] = "strong_emphasis", ["*"] = "emphasis", ["`"] = "code_span" }

local function unwrap(mark, row, col, text)
    vim.treesitter.get_parser(0, "markdown"):parse({ row, row + 1 })
    local node = vim.treesitter.get_node({ pos = { row, col }, ignore_injections = false })
    while node do
        if node:type() == styles[mark] then
            local start, first, finish, last = node:range()
            local raw = vim.treesitter.get_node_text(node, 0)
            local width = mark == "`" and #raw:match("^`+") or #mark
            local inner = raw:sub(width + 1, -width - 1)
            if mark == "`" and inner:match("^ .* $") and inner:find("%S") then
                inner = inner:sub(2, -2)
            end
            -- A selection can include the delimiters or just their visible content.
            local gap = col - first
            local padding = raw:sub(1, gap)
            local wrapped = gap > 0 and padding:match("^[*_]+$") and raw == padding .. text .. padding:reverse()
            if start == row and ((gap == 0 and raw == text) or wrapped
                or (mark == "`" and text == inner and (gap == width or gap == width + 1))) then
                vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
                api.nvim_buf_set_text(0, start, first, finish, last, vim.split(inner, "\n"))
                return true
            end
        end
        node = node:parent()
    end
end

local function format(mark, url)
    local mode = vim.fn.mode()
    if mode ~= "v" and mode ~= "V" then return end
    local region = vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), {
        type = mode, exclusive = vim.o.selection == "exclusive",
    })
    local first, last = region[1][1], region[#region][2]
    local row, col, finish = first[2] - 1, first[3] - 1, last[2] - 1
    local lines = api.nvim_buf_get_text(0, row, col, finish, last[3], {})
    local left, text, right = table.concat(lines, "\n"):match("^(%s*)(.-)(%s*)$")
    if text == "" then return end
    if mark then
        local _, offset = left:gsub("\n", "")
        local start = offset == 0 and col + #left or #left:match("[^\n]*$")
        if unwrap(mark, row + offset, start, text) then return end
    end
    if url then
        text = text:gsub("([%[%]\\])", "\\%1")
        url = url:gsub("%(", "%%28"):gsub("%)", "%%29")
        text = "[" .. text .. "](" .. url .. ")"
    else
        if mark == "`" then
            for run in text:gmatch("`+") do
                if #run >= #mark then mark = run .. "`" end
            end
            if text:match("^`") or text:match("`$") then text = " " .. text .. " " end
        end
        text = mark .. text .. mark
    end
    vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
    api.nvim_buf_set_text(0, row, col, finish, last[3], vim.split(left .. text .. right, "\n"))
end

local function web_url(value)
    return vim.trim(value):match("^https?://[^%s<>]+$")
end

local paste = vim.paste
vim.paste = function(lines, phase)
    if vim.bo.filetype == "markdown" and phase == -1 and #lines == 1
        and (vim.fn.mode() == "v" or vim.fn.mode() == "V") then
        local url = web_url(lines[1])
        if url then
            format(nil, url)
            return true
        end
    end
    return paste(lines, phase)
end

api.nvim_create_autocmd("FileType", {
    pattern = "markdown",
    callback = function(event)
        local buf = event.buf
        -- Expression mappings can run before the previous list marker has been inserted.
        vim.keymap.set("i", "<CR>", function()
            local keys = newline()
            if keys then api.nvim_feedkeys(vim.keycode(keys), "in", false) end
        end, { buffer = buf })
        vim.keymap.set("n", "<Space>x", toggle, { buffer = buf, desc = "Toggle checkbox" })
        local function bind_format(key, mark, desc)
            vim.keymap.set("x", "<Space>" .. key, function() format(mark) end, { buffer = buf, desc = desc })
        end
        bind_format("b", "**", "Bold")
        bind_format("i", "*", "Italic")
        bind_format("c", "`", "Inline code")
        vim.keymap.set("x", "<Space>l", function()
            local url = web_url(vim.fn.getreg("+"))
            if url then format(nil, url) else vim.notify("Copy a URL first") end
        end, { buffer = buf, desc = "Link selection to clipboard URL" })
        vim.keymap.set("x", "p", function()
            local reg = vim.v.register
            local url = web_url(vim.fn.getreg(reg))
            if url and vim.fn.mode() ~= "\22" then return format(nil, url) end
            local prefix = reg == '"' and "" or '"' .. reg
            local count = vim.v.count > 0 and tostring(vim.v.count) or ""
            api.nvim_feedkeys(prefix .. count .. "p", "in", false)
        end, { buffer = buf })
    end,
})
