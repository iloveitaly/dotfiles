-- ~/.config/rex/plugins/copy_last_cmd.lua
-- Rex plugin to copy the last input command + output to clipboard

local M = {}

-- Lua patterns are byte-based: match each UTF-8 prompt symbol literally.
-- Starship prints direnv, mise, python, and no-venv on the same line, before
-- the symbol. The character module ends with a non-breaking space (U+00A0),
-- which distinguishes the prompt from a ❯ that appears in command output.
local function prompt_command(line)
  for _, symbol in ipairs({ "❯", "❮" }) do
    local rest = line:match("^%s*" .. symbol .. "(.*)$")
    if rest and (rest == "" or rest:match("^%s") or rest:sub(1, 2) == "\194\160") then
      if rest:sub(1, 2) == "\194\160" then rest = rest:sub(3) end
      return rest:match("^%s*(.-)%s*$"), symbol
    end

    local _, after = line:match("^(.-)" .. symbol .. "(\194\160.*)$")
    if after then
      return after:sub(3):match("^%s*(.-)%s*$"), symbol
    end
  end
end

local function show_toast(title, msg)
  local safe_msg = msg:gsub("\\", "\\\\"):gsub('"', '\\"')
  local safe_title = title:gsub("\\", "\\\\"):gsub('"', '\\"')
  rex.exec({
    "osascript", "-e",
    string.format('display notification "%s" with title "%s"', safe_msg, safe_title)
  })
end

local MAX_FORMAT_BYTES = 983040
local MAX_TOTAL_BYTES = 8 * 1024 * 1024

local function join_strings(items, sep)
  local n = #items
  if n <= 500 then
    return table.concat(items, sep)
  end
  -- gopher-lua's table.concat pushes every element onto the registry stack and overflows
  -- around ~16k-20k items, so join in bounded chunks.
  local chunks = {}
  for s = 1, n, 500 do
    local e = math.min(s + 499, n)
    local chunk = {}
    for j = s, e do
      chunk[#chunk + 1] = items[j]
    end
    chunks[#chunks + 1] = table.concat(chunk, sep)
  end
  return join_strings(chunks, sep)
end

local function join_lines(lines)
  return join_strings(lines, "\n")
end

local function ensure_primary_screen(session_id, block_id)
  local modes_res = rex.block.call("com.superlogical.terminal", "modes", {
    session_id = session_id,
    block_id = block_id,
  })
  if modes_res and modes_res.screen == "alternate" then
    error("Cannot copy last command while in a full-screen program (alternate screen)", 0)
  end
end

local function read_terminal_content(session_id, block_id)
  local res, err = rex.block.call("com.superlogical.terminal", "format", {
    session_id = session_id,
    block_id = block_id,
    format = "text",
    trim = true,
    unwrap = true,
    max_bytes = MAX_FORMAT_BYTES,
  })
  if not res or not res.content then
    error(err or "Failed to read terminal content", 0)
  end
  if not res.id then
    return res.content
  end

  local total = res.total or #res.content
  local trimmed_head = total > MAX_TOTAL_BYTES
  local offset = trimmed_head and (total - MAX_TOTAL_BYTES) or #res.content
  local chunks = trimmed_head and {} or { res.content }

  while true do
    local part, berr = rex.block.call("com.superlogical.terminal", "blob_read", {
      session_id = session_id,
      block_id = block_id,
      id = res.id,
      offset = offset,
      max_bytes = MAX_FORMAT_BYTES,
    })
    if not part or type(part.data) ~= "string" then
      error(berr or "Failed to read terminal blob", 0)
    end
    if #part.data > 0 then
      chunks[#chunks + 1] = part.data
      offset = offset + #part.data
    end
    if part.eof or #part.data == 0 then
      break
    end
  end

  local text = join_strings(chunks, "")
  if trimmed_head then
    text = text:gsub("^[^\n]*\n", "")
  end
  return text
end

local function get_last_cmd_and_output(content)
  local lines = {}
  for line in (content .. "\n"):gmatch("(.-)\r?\n") do
    lines[#lines + 1] = line
  end

  -- The newest prompt is still being edited. Walk completed commands backwards,
  -- keeping each command's output bounded by its immediate successor prompt.
  local next_prompt
  local cmd_idx, cmd_text, cmd_symbol, last_output_line
  for i = #lines, 1, -1 do
    local command, symbol = prompt_command(lines[i])
    if command ~= nil then
      if next_prompt and command ~= "" then
        cmd_idx, cmd_text, cmd_symbol = i, command, symbol
        -- This Starship configuration has a status line before each prompt.
        last_output_line = next_prompt - 2
        break
      end
      next_prompt = i
    end
  end

  if not cmd_idx then
    error("No previous non-empty command found in this pane", 0)
  end

  local first_output_line = cmd_idx + 1
  while last_output_line >= first_output_line and lines[last_output_line]:match("^%s*$") do
    last_output_line = last_output_line - 1
  end

  local result_lines = { cmd_symbol .. " " .. cmd_text }
  for i = first_output_line, last_output_line do
    result_lines[#result_lines + 1] = lines[i]
  end

  return join_lines(result_lines), cmd_text, #result_lines
end

function M.setup(opts)
  opts = opts or {}
  local key = (opts.key ~= nil) and opts.key or "ctrl+h>y"

  rex.action({
    name = "copy_last_cmd_and_output",
    title = "Copy Last Command and Output",
    description = "Copy the most recent completed shell command and its output to the macOS clipboard",
    category = "Workflows",
    keywords = "copy last command output scrollback clipboard",
    run = function(ctx)
      if not ctx.block_id then error("No active pane found", 0) end
      ensure_primary_screen(ctx.session_id, ctx.block_id)
      local content = read_terminal_content(ctx.session_id, ctx.block_id)

      local text_to_copy, cmd_name, line_count = get_last_cmd_and_output(content)
      local r, exec_err = rex.exec({ "pbcopy" }, { env = { LC_CTYPE = "UTF-8" }, stdin = text_to_copy })
      if exec_err or not r or not r.ok then
        error("pbcopy failed: " .. tostring(exec_err or (r and r.stderr) or "no result"), 0)
      end

      -- Display toast notification
      local preview = cmd_name
      if #preview > 40 then
        preview = preview:sub(1, 37) .. "..."
      end
      show_toast("Rex", string.format("Copied '%s' (%d lines)", preview, line_count))
    end,
  })

  if key and key ~= false then
    rex.bind(key, "copy_last_cmd_and_output")
  end
end

return M
