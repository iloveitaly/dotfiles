-- Pixel mouse tracking is one event per pixel. Fine locally, sluggish over SSH.
-- SSH_AUTH_SOCK is not a signal: the local agent sets it.
local function remote_session()
  return (vim.env.SSH_TTY or vim.env.SSH_CONNECTION or vim.env.SSH_CLIENT) ~= nil
end

local MOUSE_DELAY_MS = 500
local MAX_WIDTH = 80
local MAX_HEIGHT = 30

local function is_blank(line)
  return line == nil or line:match("^%s*$") ~= nil
end

local function normalize_lines(raw_lines)
  local lines = vim.split(table.concat(raw_lines, "\n"):gsub("\r\n", "\n"), "\n")

  local first, last = 1, #lines
  while first <= last and is_blank(lines[first]) do
    first = first + 1
  end
  while last >= first and is_blank(lines[last]) do
    last = last - 1
  end
  if first > last then
    return nil
  end

  local collapsed = {}
  for i = first, last do
    local line = lines[i]
    if not (is_blank(line) and is_blank(collapsed[#collapsed])) then
      collapsed[#collapsed + 1] = line
    end
  end
  return collapsed
end

local function expand_separators(lines, width)
  local divider = string.rep("─", width)
  local out = {}
  local i = 1
  while i <= #lines do
    if lines[i]:match("^%s*%-%-%-+%s*$") then
      if #out > 0 and is_blank(out[#out]) then
        table.remove(out)
      end
      out[#out + 1] = divider
      if is_blank(lines[i + 1]) then
        i = i + 1
      end
    else
      out[#out + 1] = lines[i]
    end
    i = i + 1
  end
  return out
end

local function popup_size(lines, max_width)
  local width = 1
  local widths = {}
  for i, line in ipairs(lines) do
    local w = vim.fn.strdisplaywidth(line)
    widths[i] = w
    if w > width then
      width = w
    end
  end
  width = math.min(width, max_width)

  local height = 0
  for i = 1, #lines do
    height = height + math.max(1, math.ceil(widths[i] / width))
  end
  return width, height
end

local function setup_mouse_hover()
  local api = vim.api
  local timer = assert(vim.uv.new_timer())
  local augroup = api.nvim_create_augroup("native_mouse_hover", { clear = true })

  local hover_win = nil
  local hover_buf = nil
  local hover_anchor = nil
  local cancel_pending = nil
  local request_id = 0

  local function close_hover()
    api.nvim_clear_autocmds({ group = augroup })
    if hover_win and api.nvim_win_is_valid(hover_win) then
      pcall(api.nvim_win_close, hover_win, true)
    end
    hover_win = nil
    hover_buf = nil
    hover_anchor = nil
  end

  local function open_hover(pos, lines, is_markdown)
    close_hover()

    local max_width = math.min(MAX_WIDTH, math.max(20, vim.o.columns - 4))
    local width, _ = popup_size(lines, max_width)
    if is_markdown then
      lines = expand_separators(lines, width)
    end

    local height
    width, height = popup_size(lines, max_width)

    local mouse_row = pos.screenrow - 1
    local mouse_col = pos.screencol - 1
    local editor_rows = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0)
    local rows_above = mouse_row
    local rows_below = math.max(0, editor_rows - (mouse_row + 1))

    local place_below = (height + 2 <= rows_below) or (rows_below >= rows_above)
    local avail_rows = place_below and rows_below or rows_above
    height = math.min(height, MAX_HEIGHT, math.max(1, avail_rows - 2))

    local row = place_below and (mouse_row + 1) or math.max(0, mouse_row - (height + 2))
    local col = math.max(0, math.min(mouse_col, vim.o.columns - (width + 2)))

    local buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false

    -- plugin/after/transparency.lua clears NormalFloat and FloatBorder.
    local win = api.nvim_open_win(buf, false, {
      relative = "editor",
      anchor = "NW",
      row = row,
      col = col,
      width = width,
      height = height,
      style = "minimal",
      border = "rounded",
      zindex = 50,
    })

    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].foldenable = false
    if is_markdown then
      vim.bo[buf].filetype = "markdown"
      pcall(vim.treesitter.start, buf, "markdown")
      vim.wo[win].conceallevel = 2
      vim.wo[win].concealcursor = "n"
    end

    vim.keymap.set("n", "q", close_hover, { buffer = buf, silent = true, nowait = true })

    hover_win = win
    hover_buf = buf
    hover_anchor = { winid = pos.winid, line = pos.line, column = pos.column }

    api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter" }, {
      group = augroup,
      callback = function(ev)
        if hover_buf and ev.buf ~= hover_buf then
          close_hover()
        end
      end,
    })
    api.nvim_create_autocmd("BufLeave", {
      group = augroup,
      callback = function()
        vim.schedule(function()
          if hover_buf and api.nvim_get_current_buf() ~= hover_buf then
            close_hover()
          end
        end)
      end,
    })
    api.nvim_create_autocmd("WinScrolled", {
      group = augroup,
      callback = function(ev)
        if hover_win and tonumber(ev.match) ~= hover_win then
          close_hover()
        end
      end,
    })
  end

  local function trigger_hover()
    if api.nvim_get_mode().mode ~= "n" or vim.fn.pumvisible() ~= 0 then
      close_hover()
      return
    end

    local pos = vim.fn.getmousepos()
    if pos.winid == 0 or not api.nvim_win_is_valid(pos.winid) then
      close_hover()
      return
    end

    -- Keep the popup open if the pointer moved onto it.
    if hover_win and pos.winid == hover_win then
      return
    end

    -- Ignore other floating windows, statuslines, gutters, and empty areas.
    if api.nvim_win_get_config(pos.winid).relative ~= "" or pos.line <= 0 or pos.column <= 0 then
      close_hover()
      return
    end

    if
      hover_win
      and api.nvim_win_is_valid(hover_win)
      and hover_anchor
      and hover_anchor.winid == pos.winid
      and hover_anchor.line == pos.line
      and hover_anchor.column == pos.column
    then
      return
    end

    local buf = api.nvim_win_get_buf(pos.winid)
    if not api.nvim_buf_is_valid(buf) then
      close_hover()
      return
    end

    local line = api.nvim_buf_get_lines(buf, pos.line - 1, pos.line, false)[1]
    if not line or pos.column > #line then
      close_hover()
      return
    end

    if #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/hover" }) == 0 then
      close_hover()
      return
    end

    if cancel_pending then
      pcall(cancel_pending)
      cancel_pending = nil
    end

    request_id = request_id + 1
    local current_id = request_id
    local row = pos.line - 1
    local col = pos.column - 1

    cancel_pending = vim.lsp.buf_request_all(buf, "textDocument/hover", function(client)
      return {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = {
          line = row,
          character = vim.str_utfindex(line, client.offset_encoding, col),
        },
      }
    end, function(results)
      if current_id ~= request_id then
        return
      end
      cancel_pending = nil

      if not api.nvim_buf_is_valid(buf) or not api.nvim_win_is_valid(pos.winid) then
        close_hover()
        return
      end
      if api.nvim_get_mode().mode ~= "n" or vim.fn.pumvisible() ~= 0 then
        close_hover()
        return
      end

      local client_ids = vim.tbl_keys(results)
      table.sort(client_ids)

      local sections = {}
      local all_plaintext = true
      for _, client_id in ipairs(client_ids) do
        local resp = results[client_id]
        if resp and not resp.err and resp.result and resp.result.contents then
          local converted = vim.lsp.util.convert_input_to_markdown_lines(resp.result.contents)
          local cleaned = normalize_lines(converted)
          if cleaned then
            local is_plain = type(resp.result.contents) == "table"
              and resp.result.contents.kind == vim.lsp.protocol.MarkupKind.PlainText
            if not is_plain then
              all_plaintext = false
            end
            local client = vim.lsp.get_client_by_id(client_id)
            sections[#sections + 1] = {
              name = client and client.name or nil,
              lines = cleaned,
            }
          end
        end
      end

      if #sections == 0 then
        close_hover()
        return
      end

      local merged = {}
      for i, section in ipairs(sections) do
        if i > 1 then
          merged[#merged + 1] = "---"
        end
        if #sections > 1 and section.name then
          merged[#merged + 1] = "# " .. section.name
          merged[#merged + 1] = ""
        end
        vim.list_extend(merged, section.lines)
      end

      open_hover(pos, merged, not (#sections == 1 and all_plaintext))
    end)
  end

  vim.o.mousemoveevent = true
  vim.keymap.set("n", "<MouseMove>", function()
    request_id = request_id + 1
    if cancel_pending then
      pcall(cancel_pending)
      cancel_pending = nil
    end
    timer:stop()
    timer:start(MOUSE_DELAY_MS, 0, vim.schedule_wrap(trigger_hover))
  end, { desc = "LSP hover (mouse)" })
end

vim.api.nvim_create_autocmd("User", {
  pattern = "VeryLazy",
  once = true,
  callback = function()
    if not remote_session() then
      setup_mouse_hover()
    end
  end,
})

return {}
