-- Clipboard for sessions whose yanks may need to reach another machine:
-- every copy is emitted as OSC 52 (inside tmux this becomes a tmux buffer,
-- rebroadcast to every attached client, local or SSH). Paste prefers the
-- local Wayland clipboard when one is available, so content copied in other
-- apps remains pasteable; without a display, paste uses OSC 52 inside tmux
-- (which answers from its paste buffer) and falls back to the per-user
-- cliphist DB (shared with Linux pbcopy/pbpaste) or Neovim's cached yank
-- in write-only OSC 52 sessions like Rex or plain SSH (where OSC 52 read
-- queries time out for 10s; paste from the client via bracketed paste).
local M = {}

local function proc_lines(pid, file)
  local ok, lines = pcall(vim.fn.readfile, "/proc/" .. pid .. "/" .. file)
  return ok and lines or {}
end

local function proc_ppid(pid)
  for _, line in ipairs(proc_lines(pid, "status")) do
    local ppid = line:match("^PPid:%s+(%d+)")
    if ppid then
      return tonumber(ppid)
    end
  end
end

local function ancestor_process_named(name)
  local pid = vim.fn.getpid()

  for _ = 1, 16 do
    local ppid = proc_ppid(pid)
    if not ppid or ppid <= 1 then
      return false
    end

    local comm = proc_lines(ppid, "comm")[1] or ""
    if comm:find(name, 1, true) then
      return true
    end

    pid = ppid
  end

  return false
end

function M.setup()
  local in_tmux = vim.env.TMUX ~= nil
  local in_ssh = vim.env.SSH_TTY ~= nil or vim.env.SSH_CONNECTION ~= nil
  local in_herdr = vim.env.HERDR_PANE_ID ~= nil or ancestor_process_named("herdr")
  local in_rex = vim.env.TERM_PROGRAM == "rex" or vim.env.REX_BLOCK ~= nil or vim.env.REX_SERVER ~= nil

  if not (in_tmux or in_ssh or in_herdr or in_rex) then
    return
  end

  -- Only prefer pbcopy/pbpaste for local macOS sessions; on Linux those names
  -- are OSC 52 shims that fail without a controlling TTY and shadow wl-copy.
  if not in_ssh and vim.fn.has("mac") == 1 and vim.fn.executable("pbcopy") == 1 and vim.fn.executable("pbpaste") == 1 then
    vim.g.clipboard = {
      name = "pbcopy/pbpaste",
      copy = { ["+"] = { "pbcopy" }, ["*"] = { "pbcopy" } },
      paste = { ["+"] = { "pbpaste" }, ["*"] = { "pbpaste" } },
      cache_enabled = 0,
    }
    return
  end

  local osc52 = require("vim.ui.clipboard.osc52")
  local has_wayland = vim.env.WAYLAND_DISPLAY ~= nil
    and vim.fn.executable("wl-copy") == 1
    and vim.fn.executable("wl-paste") == 1
  local has_cliphist = vim.fn.executable("cliphist") == 1
  local cliphist_db
  if has_cliphist then
    local uv = vim.uv or vim.loop
    local uid = uv and uv.getuid and uv.getuid() or nil
    local run_dir = uid and ("/run/user/" .. uid) or nil
    if run_dir and vim.fn.isdirectory(run_dir) == 1 and vim.fn.filewritable(run_dir) == 2 then
      cliphist_db = run_dir .. "/cliphist.db"
    elseif vim.env.XDG_RUNTIME_DIR and vim.fn.isdirectory(vim.env.XDG_RUNTIME_DIR) == 1 then
      cliphist_db = vim.env.XDG_RUNTIME_DIR .. "/cliphist.db"
    else
      cliphist_db = (vim.env.XDG_CACHE_HOME or (vim.env.HOME .. "/.cache")) .. "/cliphist/db"
    end
  end

  local cached = {}

  local function copy(register)
    local emit = osc52.copy(register)

    return function(lines, regtype)
      cached[register] = { vim.deepcopy(lines), regtype }

      if has_cliphist then
        vim.fn.system({ "cliphist", "-db-path", cliphist_db, "store" }, table.concat(lines, "\n"))
      end

      if has_wayland then
        local cmd = { "wl-copy", "--sensitive", "--type", "text/plain" }
        if register == "*" then
          cmd[#cmd + 1] = "--primary"
        end
        vim.fn.system(cmd, lines)
      end

      if vim.g.omarchy_remote_clipboard_osc52 ~= false then
        emit(lines)
      end
    end
  end

  local function paste(register)
    if has_wayland then
      return function()
        local cmd = { "wl-paste", "--no-newline" }
        if register == "*" then
          cmd[#cmd + 1] = "--primary"
        end

        local lines = vim.fn.systemlist(cmd, "", 1)
        return vim.v.shell_error == 0 and lines or {}
      end
    end

    if in_tmux then
      return osc52.paste(register)
    end

    -- Rex (and many SSH terminals) handle OSC 52 writes but don't answer OSC 52
    -- read queries, which makes osc52.paste() hang for 10s on every `p` under
    -- unnamedplus. Prefer the per-user cliphist DB (shared with pbcopy/pbpaste)
    -- and fall back to Neovim's cached yank; paste from the outer client via
    -- bracketed paste (Cmd+V).
    if has_cliphist then
      return function()
        if vim.fn.filereadable(cliphist_db) == 1 then
          local first = vim.fn.systemlist({ "cliphist", "-db-path", cliphist_db, "list" })[1]
          local id = first and first:match("^([^\t]+)")
          if id then
            local lines = vim.fn.systemlist({ "cliphist", "-db-path", cliphist_db, "decode", id }, "", 1)
            if vim.v.shell_error == 0 then
              return lines
            end
          end
        end
        return cached[register] or { {}, "v" }
      end
    end

    return function()
      return cached[register] or { {}, "v" }
    end
  end

  vim.g.clipboard = {
    name = "OmarchyRemoteClipboard",
    copy = { ["+"] = copy("+"), ["*"] = copy("*") },
    paste = { ["+"] = paste("+"), ["*"] = paste("*") },
    cache_enabled = 0,
  }
end

return M
