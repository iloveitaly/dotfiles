-- ~/.config/rex/init.lua
-- Rex configuration (Lua 5.1)

local home = os.getenv("HOME") or ""
local config_dir = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
local rex_dir = config_dir .. "/rex"
local plugins_dir = rex_dir .. "/plugins"

-- 1. Extend package.path so require() resolves plugins and local modules:
--    - ~/.config/rex/plugins/<plugin>.lua
--    - ~/.config/rex/plugins/<plugin>/init.lua
--    - ~/.config/rex/plugins/<plugin>/<plugin>.lua
--    - ~/.config/rex/<module>.lua
package.path = table.concat({
  rex_dir .. "/?.lua",
  rex_dir .. "/?/init.lua",
  plugins_dir .. "/?.lua",
  plugins_dir .. "/?/init.lua",
  plugins_dir .. "/?/?.lua",
  package.path,
}, ";")

-- 2. Program Resume rules (requires Rex build with rex.set)
if type(rex.set) == "function" then
  if rex.match and rex.match.uuid then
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
  end
  rex.set("resume.trust.agy_continue", {
    command = { "agy" },
    run = { "agy", "--continue" },
    detect = true,
  })
  rex.set("resume.trust.btop", { command = { "btop" }, detect = true })
  rex.set("resume.trust.lazygit", { command = { "lazygit" }, detect = true })
end

-- 3. Helper to safely require and setup a plugin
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

-- 4. Auto-load all plugins found in ~/.config/rex/plugins/
local function load_all_plugins()
  local r, exec_err = rex.exec({ "/bin/ls", "-1", plugins_dir })
  if not r or not r.ok or not r.stdout then
    rex.log("warn", "init.lua: could not list plugins in " .. plugins_dir .. ": " .. tostring(exec_err or (r and r.stderr)))
    return
  end

  local seen = {}
  for entry in r.stdout:gmatch("[^\r\n]+") do
    if entry ~= "" and not entry:match("^%.") then
      local mod_name = entry:gsub("%.lua$", "")
      if mod_name ~= "" and not seen[mod_name] then
        seen[mod_name] = true
        use_plugin(mod_name)
      end
    end
  end
end

load_all_plugins()
