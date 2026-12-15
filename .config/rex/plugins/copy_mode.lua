-- ~/.config/rex/plugins/copy_mode.lua
-- Rex plugin: Emacs/less navigation motions and tmux-style copy transforms in copy mode.
--
-- Bindings (active inside Rex's built-in `copy` mode):
--   ctrl+a / ctrl+e         Start / end of line
--   alt+left / alt+right    Word backward / forward
--   alt+b / alt+f           Word backward / forward
--   u / d                   Page up / page down
--   shift+u / shift+d       3x half-page up / down
--   t                       Copy cursor-to-EOL, stripping newlines
--   shift+t                 Copy cursor-to-EOL, stripping newlines and leading/trailing whitespace
--   ctrl+w                  Select to end of word, yank, and trim leading/trailing whitespace

local M = {}

local UTF8_ENV = { LC_CTYPE = "UTF-8" }

local function perform_client_action(action, args)
  local req = { action = action }
  if args ~= nil then
    req.args = args
  end
  local res, err = rex.client.perform(req)
  if res == nil then
    error("copy_mode: " .. action .. " failed: " .. tostring(err), 0)
  end
end

local function transform_clipboard(mode)
  local read_res, read_err = rex.exec({ "/usr/bin/pbpaste" }, { env = UTF8_ENV, timeout = 2 })
  if not read_res or not read_res.ok or type(read_res.stdout) ~= "string" then
    error("copy_mode: pbpaste failed: " .. tostring(read_err or (read_res and read_res.stderr) or "no result"), 0)
  end

  local raw = read_res.stdout
  local transformed
  if mode == "strip_nl" then
    transformed = raw:gsub("[\r\n]+", "")
  elseif mode == "trim_eol" then
    transformed = raw:gsub("[\r\n]+", ""):match("^%s*(.-)%s*$")
  elseif mode == "trim_word" then
    transformed = raw:match("^%s*(.-)%s*$")
  else
    return
  end

  if transformed ~= raw then
    local write_res, write_err = rex.exec({ "/usr/bin/pbcopy" }, {
      env = UTF8_ENV,
      stdin = transformed,
      timeout = 2,
    })
    if not write_res or not write_res.ok then
      error("copy_mode: pbcopy failed: " .. tostring(write_err or (write_res and write_res.stderr) or "no result"), 0)
    end
  end
end

function M.setup(opts)
  opts = opts or {}

  -- Emacs line navigation (ctrl+e overrides default scroll_down in copy mode)
  rex.bind("copy/ctrl+a", "pane.copy_mode.move", { to = "line_start" })
  rex.bind("copy/ctrl+e", "pane.copy_mode.move", { to = "line_end" })

  -- Option+Arrow and Meta+b/f word navigation
  rex.bind("copy/alt+left", "pane.copy_mode.move", { to = "word_backward" })
  rex.bind("copy/alt+right", "pane.copy_mode.move", { to = "word_forward" })
  rex.bind("copy/alt+b", "pane.copy_mode.move", { to = "word_backward" })
  rex.bind("copy/alt+f", "pane.copy_mode.move", { to = "word_forward" })

  -- less-style page up/down and 3x half-page jumps (shift+d overrides default copy_to_line_end)
  rex.bind("copy/u", "pane.copy_mode.move", { to = "page_up" })
  rex.bind("copy/d", "pane.copy_mode.move", { to = "page_down" })
  rex.bind("copy/shift+u", "pane.copy_mode.move", { to = "half_page_up", count = 3 })
  rex.bind("copy/shift+d", "pane.copy_mode.move", { to = "half_page_down", count = 3 })

  -- Copy cursor-to-EOL, stripping newlines
  rex.action({
    name = "copy_mode_copy_eol",
    title = "Copy Mode: Copy to EOL (No Newline)",
    description = "Copy from copy mode cursor to end of line without trailing newline",
    category = "Selection",
    keywords = "copy mode eol line end trim newline clipboard",
    run = function()
      perform_client_action("pane.copy_mode.copy_to_line_end")
      transform_clipboard("strip_nl")
    end,
  })
  rex.bind("copy/t", "copy_mode_copy_eol")

  -- Copy cursor-to-EOL, stripping newlines and leading/trailing whitespace
  rex.action({
    name = "copy_mode_copy_eol_trim",
    title = "Copy Mode: Copy to EOL (Trimmed)",
    description = "Copy from copy mode cursor to end of line, trimming newlines and whitespace",
    category = "Selection",
    keywords = "copy mode eol line end trim whitespace clipboard",
    run = function()
      perform_client_action("pane.copy_mode.copy_to_line_end")
      transform_clipboard("trim_eol")
    end,
  })
  rex.bind("copy/shift+t", "copy_mode_copy_eol_trim")

  -- Select from cursor to end of word, yank, and trim leading/trailing whitespace
  rex.action({
    name = "copy_mode_copy_word",
    title = "Copy Mode: Copy Word (Trimmed)",
    description = "Select to end of word in copy mode, copy to clipboard, and trim whitespace",
    category = "Selection",
    keywords = "copy mode word yank trim whitespace clipboard",
    run = function()
      perform_client_action("pane.copy_mode.select", { mode = "char" })
      perform_client_action("pane.copy_mode.move", { to = "word_end" })
      perform_client_action("pane.copy_mode.yank")
      transform_clipboard("trim_word")
    end,
  })
  rex.bind("copy/ctrl+w", "copy_mode_copy_word")
end

return M
