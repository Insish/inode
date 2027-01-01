local api = vim.api
local uv = vim.uv
local paths = require("paths")
local assets = require("assets")
local preview
local sizes = vim.fs.joinpath(paths.state, "image-widths")

local destinations = vim.treesitter.query.parse("markdown_inline", "(image (link_destination) @path)")

local function repair_images(buf)
    local filename = api.nvim_buf_get_name(buf)
    local note = vim.fs.relpath(paths.root, filename)
    if not note or not vim.bo[buf].modifiable or vim.bo[buf].readonly or vim.bo[buf].modified then return end
    if vim.fn.search("assets/image-", "ncw") == 0 then return end

    local parser = vim.treesitter.get_parser(buf, "markdown")
    local edits = {}
    parser:parse(true)
    parser:for_each_tree(function(tree, lang)
        if lang:lang() ~= "markdown_inline" then return end
        for _, node in destinations:iter_captures(tree:root(), buf) do
            local old = vim.treesitter.get_node_text(node, buf)
            local prefix, asset = old:match("^([./]*)(assets/image%-%d+%-%d+%-%d+%.[a-z0-9]+)$")
            if asset and prefix:gsub("%.%.%/", "") == "" then
                local relative = paths.relative(note, asset)
                local previous = vim.fs.joinpath(vim.fs.dirname(filename), old)
                if old ~= relative and vim.fn.filereadable(vim.fs.joinpath(paths.root, asset)) == 1
                    and (not vim.fs.relpath(paths.root, previous) or vim.fn.filereadable(previous) == 0) then
                    local row, col, _, last = node:range()
                    table.insert(edits, { row, col, last, relative })
                end
            end
        end
    end)
    for i = #edits, 1, -1 do
        local row, col, last, relative = unpack(edits[i])
        api.nvim_buf_set_text(buf, row, col, row, last, { relative })
    end
end

api.nvim_create_autocmd("BufWinEnter", {
    pattern = "*.md",
    callback = function(event) repair_images(event.buf) end,
})

local function size_file(image)
    local name = vim.fs.relpath(paths.root, image.original_path) or image.original_path
    return vim.fs.joinpath(sizes, vim.fn.sha256(name))
end

local function restore_width(image)
    local file = size_file(image)
    if vim.fn.filereadable(file) == 1 then
        local width = tonumber(vim.fn.readfile(file, "", 1)[1])
        if width and width >= 1 then return width end
    end
    return math.max(1, math.floor(api.nvim_win_get_width(image.window or 0) / 2))
end

local function save_width(image, width)
    vim.fn.mkdir(sizes, "p", 448)
    vim.fn.writefile({ tostring(width) }, size_file(image))
end

local function setup_preview()
    if #api.nvim_list_uis() == 0 or not (vim.env.KITTY_WINDOW_ID or vim.env.TERM == "xterm-kitty") then
        return
    end

    preview = require("plugins")("image")
    if not preview then return end

    -- The markdown integration supplies a position but no initial size.
    local from_file = preview.from_file
    preview.from_file = function(path, opts)
        local image = from_file(path, opts)
        if image and image.namespace == "markdown" and not image.geometry.width then
            image.geometry.width = restore_width(image)
        end
        return image
    end

    preview.setup({
        backend = "kitty",
        processor = "magick_cli",
        window_overlap_clear_enabled = true,
        max_height_window_percentage = 100,
        hijack_file_patterns = false,
        integrations = {
            markdown = { download_remote_images = false },
            asciidoc = { enabled = false },
            typst = { enabled = false },
            neorg = { enabled = false },
            syslang = { enabled = false },
        },
    })
end

local function clipboard_png()
    local cmd = { "xclip", "-selection", "clipboard", "-o", "-t", "image/png" }
    if vim.env.WAYLAND_DISPLAY and vim.fn.executable("wl-paste") == 1 then
        cmd = { "wl-paste", "--no-newline", "--type", "image/png" }
    end
    if vim.fn.executable(cmd[1]) == 0 then
        return nil, "Missing " .. cmd[1]
    end

    local result = vim.system(cmd):wait(3000)
    if result.code ~= 0 or result.stdout:sub(1, 8) ~= "\137PNG\r\n\26\n" then
        return nil, "No PNG image in the clipboard"
    end
    return result.stdout
end

local function save_png(path, bytes)
    local file, err = uv.fs_open(path, "wx", 384)
    if not file then
        return nil, err
    end
    local written, write_err = uv.fs_write(file, bytes, 0)
    uv.fs_close(file)
    if written ~= #bytes then
        uv.fs_unlink(path)
        return nil, write_err or "Incomplete image"
    end
    return true
end

local function insert_image(source)
    if not vim.bo.modifiable or vim.bo.readonly then
        return vim.notify("The note is read-only", vim.log.levels.WARN)
    end

    local bytes, err
    local ext = "png"
    if source == "" then
        bytes, err = clipboard_png()
        if not bytes then
            return vim.notify(err, vim.log.levels.WARN)
        end
    else
        source = vim.fs.normalize(source)
        ext = vim.fn.fnamemodify(source, ":e"):lower()
        if not vim.tbl_contains({ "png", "jpg", "jpeg", "gif", "webp", "avif" }, ext)
            or vim.fn.filereadable(source) == 0 then
            return vim.notify("Expected a readable image file", vim.log.levels.WARN)
        end
    end

    local dir = vim.fs.joinpath(paths.root, "assets")
    local name = ("image-%s-%06d.%s"):format(os.date("%Y%m%d-%H%M%S"), uv.hrtime() % 1000000, ext)
    local relative = paths.relative(paths.current(), "assets/" .. name)
    local path = vim.fs.joinpath(dir, name)
    vim.fn.mkdir(dir, "p", 448)
    local ok
    if bytes then
        ok, err = save_png(path, bytes)
    else
        ok, err = uv.fs_copyfile(source, path, { excl = true })
    end
    if not ok then
        return vim.notify(err, vim.log.levels.ERROR)
    end

    local link = "![image](" .. relative .. ")"
    assets.track(api.nvim_get_current_buf(), name)
    if api.nvim_get_current_line() == "" then
        api.nvim_set_current_line(link)
    else
        vim.fn.append(vim.fn.line("."), link)
        api.nvim_win_set_cursor(0, { vim.fn.line(".") + 1, 0 })
    end
end

local function current_image()
    if not preview then return end
    local win = api.nvim_get_current_win()
    local buf = api.nvim_get_current_buf()
    local row = api.nvim_win_get_cursor(win)[1] - 1
    for _, image in ipairs(preview.get_images({ window = win, buffer = buf })) do
        if image.geometry.y == row and image.rendered_geometry.width then
            return image, win, buf
        end
    end
end

local function fullscreen()
    local source = current_image()
    if not source then return false end
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = "inode-image"
    local function bounds()
        return { relative = "editor", row = 0, col = 0, width = vim.o.columns,
            height = math.max(1, vim.o.lines - vim.o.cmdheight - 1) }
    end
    local config = bounds()
    config.style, config.zindex, config.border = "minimal", 90, "none"
    local win = api.nvim_open_win(buf, true, config)
    local image
    local function close()
        if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
    end
    local function render()
        if not api.nvim_win_is_valid(win) then return end
        local width, height = api.nvim_win_get_width(win), api.nvim_win_get_height(win)
        local term = require("image/utils/term").get_size()
        local w, h = require("image/utils/math").adjust_to_aspect_ratio(
            term, source.image_width, source.image_height, width, height)
        image:render({ width = w, height = h, x = math.floor((width - w) / 2), y = math.floor((height - h) / 2) })
    end
    for _, key in ipairs({ "<Esc>", "q", "<CR>" }) do
        vim.keymap.set("n", key, close, { buffer = buf })
    end
    api.nvim_create_autocmd("BufWipeout", { buffer = buf, callback = function()
        if image then image:clear() end
    end })
    api.nvim_create_autocmd("WinLeave", { buffer = buf, callback = function() vim.schedule(close) end })
    api.nvim_create_autocmd("VimResized", { buffer = buf, callback = function()
        api.nvim_win_set_config(win, bounds())
        vim.schedule(render)
    end })
    local ok, err = pcall(function()
        image = assert(preview.from_file(source.original_path, {
            window = win, buffer = buf, namespace = "inode-viewer",
        }), "Image unavailable")
        render()
    end)
    if not ok then
        close()
        vim.notify(tostring(err), vim.log.levels.WARN)
    end
    return true
end

local function zoom(key)
    local image, win, buf = current_image()
    if not image then return key end
    local delta = key == "=" and 4 or -4
    local width = image.rendered_geometry.width + delta * vim.v.count1
    local target = math.max(1, math.min(width, api.nvim_win_get_width(win)))
    vim.schedule(function()
        if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
            image:render({ width = target, height = 0 })
            save_width(image, target)
        end
    end)
    return ""
end

api.nvim_create_autocmd("FileType", {
    pattern = "markdown",
    callback = function(event)
        api.nvim_buf_create_user_command(event.buf, "Image", function(cmd)
            insert_image(cmd.args)
        end, { nargs = "?", complete = "file" })
        vim.keymap.set("n", "<Space>p", "<Cmd>Image<CR>", { buffer = event.buf, desc = "Paste image" })
        if preview then
            for _, key in ipairs({ "=", "-" }) do
                vim.keymap.set("n", key, function() return zoom(key) end, { buffer = event.buf, expr = true })
            end
        end
    end,
})

setup_preview()

return { current = current_image, fullscreen = fullscreen }
