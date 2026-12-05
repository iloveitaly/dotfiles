-- ~/.config/rex/init.lua
-- Rex configuration (Lua 5.1)

local home = os.getenv("HOME") or ""
local config_dir = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
local data_dir = os.getenv("XDG_DATA_HOME") or (home .. "/.local/share")
local rex_dir = config_dir .. "/rex"
local plugins_dir = rex_dir .. "/plugins"

local function file_exists(path)
  local f = io.open(path, "r")
  if not f then
    return false
  end
  f:close()
  return true
end

-- 1. Extend package.path so require() resolves local single-file plugins and modules:
--    - ~/.config/rex/plugins/<plugin>.lua
--    - ~/.config/rex/<module>.lua
--    - ~/.config/rex/<module>/init.lua
package.path = table.concat({
  rex_dir .. "/?.lua",
  rex_dir .. "/?/init.lua",
  plugins_dir .. "/?.lua",
  package.path,
}, ";")

-- 2. Program Resume rules
rex.set("resume.trust.agy", {
  command = { "agy", { "--resume", "--conversation", "-r" }, rex.match.uuid },
  flags = {
    ["--dangerously-skip-permissions"] = "keep",
    ["--sandbox"] = "keep",
    ["--remote-agent"] = "keep",
    ["--remote-control"] = "keep",
    ["--mode"] = { "keep", values = 1 },
    ["--model"] = { "keep", values = 1 },
    ["--effort"] = { "keep", values = 1 },
    ["--agent"] = { "keep", values = 1 },
    ["--project"] = { "keep", values = 1 },
    ["--add-dir"] = { "keep", values = 1 },
    ["--continue"] = "drop",
    ["-c"] = "drop",
    ["--prompt-interactive"] = { "drop", values = 1 },
    ["-i"] = { "drop", values = 1 },
  },
  except = {
    "acp", "agent", "agents", "changelog", "conversations", "help",
    "install", "mcp", "mic-serve", "models", "plugin", "plugins",
    "remote-control", "update",
  },
  detect = true,
})
rex.set("resume.trust.agy_continue", {
  command = { "agy" },
  run = { "agy", "--continue" },
  detect = true,
})
rex.set("resume.trust.btop", { command = { "btop" }, detect = true })
rex.set("resume.trust.lazygit", { command = { "lazygit" }, detect = true })

-- 3. External plugins via Amber (https://github.com/rawnly/amber)
local amber_lua = data_dir .. "/rex/amber/amber.lua"
if file_exists(amber_lua) then
  local amber = dofile(amber_lua)
  local local_process_tree = plugins_dir .. "/rex-process-tree"
  local process_tree_spec = { "iloveitaly/rex-process-tree" }
  if file_exists(local_process_tree .. "/lua/rex-process-tree/init.lua") then
    process_tree_spec.path = local_process_tree
  end

  amber.setup({
    plugins = {
      { "iloveitaly/rex-extrakto" },
      process_tree_spec,
      {
        "xeind/rex-fingers",
        build = "zsh -l -c 'go build -o bin/rex-fingers .'",
        opts = {
          binary = data_dir .. "/rex/plugins/xeind/rex-fingers/bin/rex-fingers",
          key = "ctrl+h>shift+f",
          window_key = false,
          -- Default qwerty hint alphabet minus `h`: rex-fingers only reserves `ctrl+b`
          -- and the full trigger sequence, so including `h` makes it bind `ctrl+h`
          -- globally (for ctrl_action) and conflict with all `ctrl+h>...` sequences.
          alphabet = "asdfwerzxvjkluopgtyb",
        },
      },
      {
        "DeepanshuMishraa/leaf",
        main = "leaf",
        -- Installs the prebuilt leaf binary matching this checkout to ~/.local/bin.
        build = [[LEAF_VERSION=$(awk -F'"' '/^version/ {print $2; exit}' Cargo.toml) sh site/public/install.sh]],
      },
    },
  })
end

-- 4. Helper to safely require and setup a plugin
local function use_plugin(name, opts)
  local ok, plugin = pcall(require, name)
  if not ok then
    rex.log("error", "init.lua: failed to require " .. tostring(name) .. ": " .. tostring(plugin))
    return nil, plugin
  end
  if type(plugin) == "table" and type(plugin.setup) == "function" then
    local setup_ok, err = pcall(plugin.setup, opts or {})
    if not setup_ok then
      rex.log("error", "init.lua: setup failed for " .. tostring(name) .. ": " .. tostring(err))
      return nil, err
    end
  end
  return plugin
end

-- 5. Auto-load all local .lua plugins found in ~/.config/rex/plugins/
local function load_all_plugins()
  local r, exec_err = rex.exec({ "/bin/ls", "-1", plugins_dir })
  if not r or not r.ok or not r.stdout then
    rex.log("warn", "init.lua: could not list plugins in " .. plugins_dir .. ": " .. tostring(exec_err or (r and r.stderr)))
    return
  end

  local seen = {}
  for entry in r.stdout:gmatch("[^\r\n]+") do
    local mod_name = entry:match("^([^%.].*)%.lua$")
    if mod_name and mod_name ~= "" and not seen[mod_name] then
      seen[mod_name] = true
      use_plugin(mod_name)
    end
  end
end

load_all_plugins()
