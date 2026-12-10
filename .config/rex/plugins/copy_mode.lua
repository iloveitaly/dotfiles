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

local GET_CHANGE_COUNT_PY = [[
import ctypes
objc = ctypes.cdll.LoadLibrary("/usr/lib/libobjc.A.dylib")
ctypes.cdll.LoadLibrary("/System/Library/Frameworks/AppKit.framework/AppKit")
objc.objc_getClass.restype = ctypes.c_void_p
objc.sel_registerName.restype = ctypes.c_void_p
objc.objc_msgSend.restype = ctypes.c_void_p
objc.objc_msgSend.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
pb = objc.objc_msgSend(objc.objc_getClass(b"NSPasteboard"), objc.sel_registerName(b"generalPasteboard"))
objc.objc_msgSend.restype = ctypes.c_long
print(objc.objc_msgSend(pb, objc.sel_registerName(b"changeCount")))
]]

local POSTPROCESS_CLIPBOARD_PY = [[
import ctypes
import os
import subprocess
import sys
import time

mode = sys.argv[1]
before_cc = int(sys.argv[2])

objc = ctypes.cdll.LoadLibrary("/usr/lib/libobjc.A.dylib")
ctypes.cdll.LoadLibrary("/System/Library/Frameworks/AppKit.framework/AppKit")
objc.objc_getClass.restype = ctypes.c_void_p
objc.sel_registerName.restype = ctypes.c_void_p
objc.objc_msgSend.restype = ctypes.c_void_p
objc.objc_msgSend.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
pb = objc.objc_msgSend(objc.objc_getClass(b"NSPasteboard"), objc.sel_registerName(b"generalPasteboard"))
sel_cc = objc.sel_registerName(b"changeCount")
objc.objc_msgSend.restype = ctypes.c_long

deadline = time.monotonic() + 1.5
changed = False
while time.monotonic() < deadline:
    if objc.objc_msgSend(pb, sel_cc) != before_cc:
        changed = True
        break
    time.sleep(0.01)

if not changed:
    sys.exit(0)

env = dict(os.environ, LC_CTYPE="UTF-8")
raw = subprocess.check_output(["/usr/bin/pbpaste"], env=env).decode("utf-8", errors="surrogateescape")

if mode == "strip_nl":
    transformed = raw.replace("\r", "").replace("\n", "")
elif mode == "trim_eol":
    transformed = raw.replace("\r", "").replace("\n", "").strip()
elif mode == "trim_word":
    transformed = raw.strip()
else:
    sys.exit(0)

if transformed != raw:
    subprocess.run(
        ["/usr/bin/pbcopy"],
        input=transformed.encode("utf-8", errors="surrogateescape"),
        env=env,
        check=True,
    )
]]

local function read_clipboard_change_count()
  local r = rex.exec({ "/usr/bin/python3", "-c", GET_CHANGE_COUNT_PY }, { timeout = 2 })
  if r and r.ok and type(r.stdout) == "string" then
    return r.stdout:match("^%s*(%d+)%s*$")
  end
  return nil
end

local function schedule_clipboard_postprocess(mode)
  local before_cc = read_clipboard_change_count()
  if not before_cc then
    return
  end
  rex.exec.start(
    { "/usr/bin/python3", "-c", POSTPROCESS_CLIPBOARD_PY, mode, before_cc },
    { detach = true, stdout = false, stderr = false }
  )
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
      schedule_clipboard_postprocess("strip_nl")
      rex.client.queue("pane.copy_mode.copy_to_line_end")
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
      schedule_clipboard_postprocess("trim_eol")
      rex.client.queue("pane.copy_mode.copy_to_line_end")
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
      schedule_clipboard_postprocess("trim_word")
      rex.client.queue("pane.copy_mode.select", { mode = "char" })
      rex.client.queue("pane.copy_mode.move", { to = "word_end" })
      rex.client.queue("pane.copy_mode.yank")
    end,
  })
  rex.bind("copy/ctrl+w", "copy_mode_copy_word")
end

return M
