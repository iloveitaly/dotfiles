-- ~/.config/rex/plugins/rex-fingers.lua
-- Loads the rex-fingers release installed at ~/.config/rex/plugins/rex-fingers/
-- (https://github.com/xeind/rex-fingers; binary & release files live outside dotfiles).

local M = {}

function M.setup(opts)
  opts = opts or {}
  local home = os.getenv("HOME") or ""
  local config_dir = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
  local fingers_dir = config_dir .. "/rex/plugins/rex-fingers"
  local init_file = fingers_dir .. "/lua/rex-fingers/init.lua"
  local binary = fingers_dir .. "/bin/rex-fingers"

  local f = io.open(init_file, "r")
  if not f then
    rex.log("warn", "rex-fingers: not installed at " .. fingers_dir)
    return
  end
  f:close()

  local fingers = dofile(init_file)
  local cfg = {
    binary = binary,
    key = "ctrl+h>shift+f",
    window_key = false,
  }
  for k, v in pairs(opts) do
    cfg[k] = v
  end
  fingers.setup(cfg)
end

return M
