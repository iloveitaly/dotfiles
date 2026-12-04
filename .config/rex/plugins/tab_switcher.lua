-- ~/.config/rex/plugins/tab_switcher.lua
-- Rex plugin: fuzzy pane/block switcher across all connected machines & sessions.
-- Supports both floating fzf popup (with live pane preview) and native Command Palette
-- picker (rex.ui.pick on Rex API rev 17+, with automatic fzf fallback).

local M = {}

local TERMINAL_CREATOR = "com.superlogical.terminal"
local SWITCH_TITLE_PREFIX = "__REX_TAB_SWITCH__:"
local SELF_PROCESS_NAME = "rex-tab-switcher"
local SELF_BLOCK_LABEL = "tab-switcher"
local MAX_PICK_ITEMS = 2000

local STATUS_PRIORITY = {
  blocked = 4,
  error = 3,
  working = 2,
  done = 1,
}

local cached_rex_bin = nil
local cached_machine_name = nil

local function sanitize_field(val, fallback)
  if type(val) ~= "string" then
    return fallback
  end
  local cleaned = val:gsub("\27", ""):gsub("[\t\r\n]+", " "):match("^%s*(.-)%s*$")
  if cleaned == "" then
    return fallback
  end
  return cleaned
end

local function utf8_len(s)
  if type(s) ~= "string" or s == "" then
    return 0
  end
  local count = 0
  for i = 1, #s do
    local b = s:byte(i)
    if b < 128 or b >= 192 then
      count = count + 1
    end
  end
  return count
end

local function utf8_truncate(s, max_chars)
  if type(s) ~= "string" or max_chars <= 0 then
    return ""
  end
  if utf8_len(s) <= max_chars then
    return s
  end
  if max_chars == 1 then
    return "…"
  end
  local target = max_chars - 1
  local chars = 0
  local cut_at = #s
  for i = 1, #s do
    local b = s:byte(i)
    if b < 128 or b >= 192 then
      if chars == target then
        cut_at = i - 1
        break
      end
      chars = chars + 1
    end
  end
  return s:sub(1, cut_at) .. "…"
end

local function pad_right(s, width)
  local len = utf8_len(s)
  if len >= width then
    return s
  end
  return s .. string.rep(" ", width - len)
end

local function shorten_home(path, block_home)
  if not path or path == "" then
    return nil
  end
  local home = (block_home and block_home ~= "" and block_home) or os.getenv("HOME")
  if home and home ~= "" then
    if path == home then
      return "~"
    end
    local prefix = home .. "/"
    if path:sub(1, #prefix) == prefix then
      return "~/" .. path:sub(#prefix + 1)
    end
  end
  return path
end

local function pick_proc_name(proc)
  if not proc then
    return nil
  end
  -- Match Rex's process priority: script -> argv0 -> name
  local raw = proc.script or proc.argv0 or proc.name
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  -- Strip leading '-' from login shells, path prefix, and in-place upgrade suffixes
  local name = raw:gsub("^%-", ""):match("([^/]+)$") or raw
  name = name:gsub("%s*%(deleted%)$", ""):gsub("%.%d+%.old$", "")
  if name == "" then
    return nil
  end
  return name
end

local function find_local_rex_bin()
  if cached_rex_bin then
    return cached_rex_bin
  end

  local r = rex.exec({ "zsh", "-l", "-c", "command -v rex 2>/dev/null || true" })
  if r and r.ok and type(r.stdout) == "string" then
    local p = r.stdout:match("^%s*(.-)%s*$")
    if p ~= "" then
      cached_rex_bin = p
      return p
    end
  end

  local home = os.getenv("HOME") or ""
  local fallback_bins = {
    home ~= "" and (home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex") or nil,
    "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
  }
  for _, candidate in ipairs(fallback_bins) do
    local chk = rex.exec({ "test", "-x", candidate })
    if chk and chk.ok then
      cached_rex_bin = candidate
      return candidate
    end
  end

  cached_rex_bin = "rex"
  return cached_rex_bin
end

local function local_machine_name()
  if cached_machine_name then
    return cached_machine_name
  end
  local res = rex.exec({ "hostname", "-s" })
  if res and res.ok and type(res.stdout) == "string" then
    local name = sanitize_field(res.stdout, nil)
    if name then
      cached_machine_name = name
      return name
    end
  end
  cached_machine_name = "local"
  return cached_machine_name
end

local function pick_program_status(records)
  if type(records) ~= "table" then
    return ""
  end
  local best_prio = 0
  local best_label = ""
  for _, rec in ipairs(records) do
    if type(rec) == "table" and type(rec.state) == "string" then
      local prio = STATUS_PRIORITY[rec.state] or 0
      if prio > best_prio then
        best_prio = prio
        if rec.state == "blocked" and type(rec.kind) == "string" and rec.kind ~= "" then
          best_label = "blocked:" .. rec.kind
        else
          best_label = rec.state
        end
        if type(rec.progress) == "number" and rec.progress >= 0 and rec.progress <= 100 then
          best_label = best_label .. " " .. tostring(rec.progress) .. "%"
        end
      end
    end
  end
  return best_label
end

local function format_ports(ports_list)
  if type(ports_list) ~= "table" or #ports_list == 0 then
    return ""
  end
  local seen = {}
  local nums = {}
  for _, p in ipairs(ports_list) do
    local port = type(p) == "table" and tonumber(p.port) or nil
    if port and not seen[port] then
      seen[port] = true
      nums[#nums + 1] = port
    end
  end
  if #nums == 0 then
    return ""
  end
  table.sort(nums)
  local shown = {}
  local limit = math.min(#nums, 3)
  for i = 1, limit do
    shown[i] = ":" .. tostring(nums[i])
  end
  local out = table.concat(shown, ",")
  if #nums > 3 then
    out = out .. ",+" .. tostring(#nums - 3)
  end
  return out
end

local function decode_file_uri(raw)
  if raw:sub(1, 7) ~= "file://" then
    return raw
  end
  local path = raw:gsub("^file://[^/]*", "")
  return (path:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

local function get_block_metadata(api, session_id, block)
  local is_terminal = (not block.creator_name or block.creator_name == TERMINAL_CREATOR)
  if not is_terminal then
    local non_term_title = sanitize_field(block.label, nil) or sanitize_field(block.flavor, nil) or "(block)"
    local non_term_app = sanitize_field(block.creator_name, "-")
    return {
      title = non_term_title,
      pwd = nil,
      app = non_term_app,
      status = "",
      ports = "",
    }
  end

  local pwd_path = nil
  local app_name = nil
  local block_home = nil
  local term_title = nil
  local status = ""
  local ports = ""

  local pwd_res = api.block.call(TERMINAL_CREATOR, "pwd", {
    session_id = session_id,
    block_id = block.block_id,
  })
  if pwd_res and type(pwd_res.pwd) == "string" and pwd_res.pwd ~= "" then
    local stripped = decode_file_uri(pwd_res.pwd)
    if stripped ~= "" then
      pwd_path = stripped
    end
  end

  local proc_res = api.block.call(TERMINAL_CREATOR, "process", {
    session_id = session_id,
    block_id = block.block_id,
  })
  if proc_res then
    block_home = proc_res.home

    if proc_res.foreground then
      app_name = pick_proc_name(proc_res.foreground)
      if not pwd_path and proc_res.foreground.cwd and proc_res.foreground.cwd ~= "" then
        pwd_path = proc_res.foreground.cwd
      end
    end

    if proc_res.ancestors then
      for _, ancestor in ipairs(proc_res.ancestors) do
        if not app_name and ancestor.name ~= "login" then
          app_name = pick_proc_name(ancestor)
        end
        if not pwd_path and ancestor.cwd and ancestor.cwd ~= "" then
          pwd_path = ancestor.cwd
        end
      end
    end

    if proc_res.child then
      if not app_name then
        app_name = pick_proc_name(proc_res.child)
      end
      if not pwd_path and proc_res.child.cwd and proc_res.child.cwd ~= "" then
        pwd_path = proc_res.child.cwd
      end
    end
  end

  local title_res = api.block.call(TERMINAL_CREATOR, "title", {
    session_id = session_id,
    block_id = block.block_id,
  })
  if title_res and type(title_res.title) == "string" and title_res.title ~= "" then
    term_title = sanitize_field(title_res.title, nil)
  end

  local status_res = api.block.call(TERMINAL_CREATOR, "program_status", {
    session_id = session_id,
    block_id = block.block_id,
  })
  if status_res and status_res.records then
    status = pick_program_status(status_res.records)
  end

  local ports_res = api.block.call(TERMINAL_CREATOR, "ports", {
    session_id = session_id,
    block_id = block.block_id,
  })
  if ports_res and ports_res.ports then
    ports = format_ports(ports_res.ports)
  end

  return {
    title = term_title,
    pwd = shorten_home(pwd_path, block_home),
    app = app_name,
    status = status,
    ports = ports,
  }
end

local function format_location(window, w_idx, layer, b_idx)
  local custom_win = (type(window.label) == "string" and window.label ~= "" and not window.label:match("^Window %x+$"))
    and sanitize_field(window.label, nil)
    or nil
  local base = custom_win or tostring(w_idx)

  local loc = base
  local n_blocks = #(layer.blocks or {})
  if layer.kind == "floating" then
    if layer.state == "minimized" then
      loc = base .. ".min"
    elseif n_blocks > 1 then
      loc = base .. ".f" .. tostring(b_idx)
    else
      loc = base .. ".float"
    end
  else
    local has_multiple_layers = #(window.layers or {}) > 1
    if n_blocks > 1 or has_multiple_layers then
      loc = base .. "." .. tostring(b_idx)
    end
  end

  return loc
end

local function format_pane_title(window, block, term_title)
  local custom_block = (type(block.label) == "string" and block.label ~= "" and block.label ~= "shell")
    and sanitize_field(block.label, nil)
    or nil
  local custom_win = (type(window.label) == "string" and window.label ~= "" and not window.label:match("^Window %x+$"))
    and sanitize_field(window.label, nil)
    or nil

  if custom_block and term_title and custom_block ~= term_title then
    return custom_block .. " · " .. term_title
  end
  return custom_block or term_title or custom_win or "(untitled)"
end

-- Resolve the client_id valid on `api`'s server (since client IDs are per-server).
local function resolve_target_client_id(api, preferred_client_id)
  local res = api.call("client.list")
  if not res or not res.clients then
    return ""
  end

  local apps = {}
  for _, c in ipairs(res.clients) do
    local is_connected = (c.connection_state == nil or c.connection_state == "connected")
    if is_connected then
      if preferred_client_id and c.client_id == preferred_client_id then
        return preferred_client_id
      end
      if c.info and c.info.kind == "app" then
        apps[#apps + 1] = c
      end
    end
  end

  if #apps == 1 then
    return apps[1].client_id or ""
  end

  for _, c in ipairs(apps) do
    if c.info and c.info.platform == "macos" then
      return c.client_id or ""
    end
  end

  return ""
end

local function collect_server_entries(api, server_label, machine_name, preferred_client_id, active_ctx, out_entries)
  local list_res, list_err = api.call("session.list")
  if not list_res then
    return nil, list_err
  end

  local target_client_id = sanitize_field(resolve_target_client_id(api, preferred_client_id), "none")
  local safe_machine = sanitize_field(machine_name, "local")
  -- Use non-empty sentinel values ("local", "none") so IFS=$'\t' read never collapses empty columns
  local safe_server = sanitize_field(server_label, "local")

  for _, s in ipairs(list_res.sessions or {}) do
    local view = api.session.view({ session_id = s.session_id })
    if not view then
      -- Fresh streams (such as rex.server() or rex do) may need attaching before session.view;
      -- session.attach returns the current view directly.
      local att = api.session.attach({ session_id = s.session_id })
      view = (att and att.view) or api.session.view({ session_id = s.session_id })
    end

    local session_name = sanitize_field(s.label, s.session_id)

    for w_idx, w in ipairs((view and view.windows) or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for b_idx, blk in ipairs(layer.blocks or {}) do
          if blk.block_id and blk.block_id ~= "" and blk.label ~= SELF_BLOCK_LABEL then
            local meta = get_block_metadata(api, s.session_id, blk)
            if meta.app ~= SELF_PROCESS_NAME then
              local loc = format_location(w, w_idx, layer, b_idx)
              if w.zoomed_block_id == blk.block_id or w.tiled_zoomed_block_id == blk.block_id then
                loc = loc .. " [zoom]"
              end

              local title = sanitize_field(format_pane_title(w, blk, meta.title), "(untitled)")
              local is_current = (
                active_ctx ~= nil
                and active_ctx.server == safe_server
                and active_ctx.session_id == s.session_id
                and active_ctx.block_id == blk.block_id
              )

              out_entries[#out_entries + 1] = {
                server = safe_server,
                machine = safe_machine,
                client_id = target_client_id,
                session_id = s.session_id,
                session_name = session_name,
                window_id = w.window_id,
                layer_id = sanitize_field(layer.layer_id, "none"),
                layer_kind = sanitize_field(layer.kind, "tiled"),
                layer_state = sanitize_field(layer.state, "normal"),
                block_id = blk.block_id,
                loc = sanitize_field(loc, "-"),
                title = title,
                pwd = sanitize_field(meta.pwd, "-"),
                app = sanitize_field(meta.app, "-"),
                status = sanitize_field(meta.status, ""),
                ports = sanitize_field(meta.ports, ""),
                is_current = is_current,
                is_window_focused = (w.focused_block_id == blk.block_id),
              }
            end
          end
        end
      end
    end
  end

  return true
end

function M._collect_local_entries()
  local entries = {}
  local ok, err = collect_server_entries(rex, "local", local_machine_name(), nil, nil, entries)
  if not ok then
    error("tab_switcher: failed to list local sessions: " .. tostring(err), 0)
  end
  return entries
end

local function plugin_dir_path()
  local src = debug.getinfo(1, "S").source or ""
  local path = src:gsub("^@", "")
  local dir = path:match("^(.*)[/\\][^/\\]+$")
  if dir and dir ~= "" then
    return dir
  end
  local home = os.getenv("HOME") or ""
  local cfg = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
  return cfg .. "/rex/plugins"
end

local function collect_all_entries(ctx, local_rex_bin)
  local entries = {}
  local is_remote = type(ctx.server) == "string" and ctx.server ~= ""
  local active_server = is_remote and ctx.server or "local"
  local active_machine = is_remote and ctx.server or local_machine_name()
  local active_ctx = {
    server = active_server,
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  }

  -- 1. Collect from the server handling this action (local or ctx.server)
  local ok, err = collect_server_entries(rex, active_server, active_machine, ctx.client_id, active_ctx, entries)
  if not ok then
    error("tab_switcher: failed to list sessions: " .. tostring(err), 0)
  end

  -- 2. When triggered from a remote server, also query the local Mac server via local CLI
  if is_remote then
    local lua_expr = string.format(
      "package.path = %q .. ';' .. package.path; return require('tab_switcher')._collect_local_entries()",
      plugin_dir_path() .. "/?.lua"
    )
    local res = rex.exec({ local_rex_bin, "do", "-e", lua_expr, "--json" }, { timeout = 5 })
    if res and res.ok and type(res.stdout) == "string" and res.stdout ~= "" then
      local local_entries = rex.json.decode(res.stdout)
      if type(local_entries) == "table" then
        for _, entry in ipairs(local_entries) do
          entries[#entries + 1] = entry
        end
      end
    end
  end

  -- 3. Collect from all other connected remote servers exposed via rex.servers()
  if type(rex.servers) == "function" then
    for _, srv_name in ipairs(rex.servers()) do
      if srv_name ~= ctx.server then
        local srv_ok, srv_api = pcall(rex.server, srv_name)
        if srv_ok and srv_api then
          local ok_srv, err_srv = pcall(collect_server_entries, srv_api, srv_name, srv_name, nil, active_ctx, entries)
          if not ok_srv then
            rex.log("warn", "tab_switcher: skipping server " .. tostring(srv_name) .. ": " .. tostring(err_srv))
          end
        end
      end
    end
  end

  return entries
end

M._collect_all_entries = function(ctx)
  return collect_all_entries(ctx or {}, find_local_rex_bin())
end

local function format_status_badge(status)
  if not status or status == "" then
    return ""
  end
  if status:sub(1, 7) == "blocked" or status == "error" then
    return string.format("  \27[1;38;2;224;108;117m[%s]\27[0m", status)
  elseif status == "working" then
    return string.format("  \27[38;2;229;192;123m[%s]\27[0m", status)
  else
    return string.format("  \27[38;2;152;195;121m[%s]\27[0m", status)
  end
end

local function format_ports_badge(ports)
  if not ports or ports == "" then
    return ""
  end
  return string.format("  \27[38;2;86;182;194m%s\27[0m", ports)
end

local function format_fzf_rows(entries)
  local w_machine, w_session, w_loc, w_title, w_pwd, w_app = 0, 0, 0, 0, 0, 0
  for _, e in ipairs(entries) do
    local shown_title = utf8_truncate(e.title, 52)
    w_machine = math.min(14, math.max(w_machine, utf8_len(e.machine)))
    w_session = math.min(20, math.max(w_session, utf8_len(e.session_name)))
    w_loc = math.min(14, math.max(w_loc, utf8_len(e.loc)))
    w_title = math.min(44, math.max(w_title, utf8_len(shown_title)))
    w_pwd = math.min(38, math.max(w_pwd, utf8_len(e.pwd)))
    w_app = math.min(16, math.max(w_app, utf8_len(e.app)))
  end

  local rows = {}
  for _, e in ipairs(entries) do
    local marker = " "
    if e.is_current then
      marker = "\27[38;2;152;195;121m●\27[0m"
    elseif e.is_window_focused then
      marker = "\27[38;2;92;99;112m›\27[0m"
    end

    local title_col = pad_right(utf8_truncate(e.title, 52), w_title)
    local display = string.format(
      "%s \27[38;2;86;182;194m%s\27[0m  \27[1;38;2;97;175;239m%s\27[0m  \27[38;2;229;192;123m%s\27[0m  \27[38;2;220;223;228m%s\27[0m  \27[38;2;152;195;121m%s\27[0m  \27[38;2;198;120;221m%s\27[0m%s%s",
      marker,
      pad_right(e.machine, w_machine),
      pad_right(e.session_name, w_session),
      pad_right(e.loc, w_loc),
      title_col,
      pad_right(e.pwd, w_pwd),
      pad_right(e.app, w_app),
      format_status_badge(e.status),
      format_ports_badge(e.ports)
    )

    rows[#rows + 1] = table.concat({
      e.server,
      e.client_id,
      e.session_id,
      e.window_id,
      e.layer_id,
      e.layer_kind,
      e.block_id,
      display,
    }, "\t")
  end
  return rows
end

M._format_fzf_rows = format_fzf_rows

-- When the floating layer runs on a remote server (e.g. BiancoBox), that server may not have
-- a network route back to the Mac's local Unix socket. Watch the layer block from the Mac and
-- perform cross-server switches locally when the popup emits the switch title marker.
local function start_remote_switch_bridge(local_rex_bin, remote_server, remote_session_id, layer_id, layer_block_id)
  local watcher_lua = [=[
local target_block = rex.args.block_id
local target_layer = rex.args.layer_id
local remote_srv = rex.args.remote_server
local remote_sid = rex.args.remote_session
local local_rex = rex.args.local_rex
local prefix = rex.args.prefix

local function run_switch(payload)
  local srv, cid, sid, wid, lid, lkind, bid = payload:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
  if not sid or sid == "" or not wid or wid == "" then
    return
  end

  local srv_prefix = { local_rex }
  if srv ~= "" and srv ~= "local" then
    srv_prefix[#srv_prefix + 1] = "-S"
    srv_prefix[#srv_prefix + 1] = srv
  end

  local function with_srv(extra)
    local cmd = {}
    for _, v in ipairs(srv_prefix) do
      cmd[#cmd + 1] = v
    end
    for _, v in ipairs(extra) do
      cmd[#cmd + 1] = v
    end
    return cmd
  end

  if lkind == "floating" and lid ~= "" and lid ~= "none" then
    local layer_args = rex.json.encode({ layer_id = lid, state = "normal", focus = true })
    if layer_args then
      rex.exec(with_srv({ "api", "call", "-s", sid, "session.set_layer_state", layer_args }), { timeout = 5 })
    end
  end

  local select_cmd = with_srv({})
  if cid ~= "" and cid ~= "none" then
    select_cmd[#select_cmd + 1] = "-C"
    select_cmd[#select_cmd + 1] = cid
  end
  select_cmd[#select_cmd + 1] = "do"
  select_cmd[#select_cmd + 1] = "session.select"
  select_cmd[#select_cmd + 1] = "session_id=" .. sid
  select_cmd[#select_cmd + 1] = "window_id=" .. wid
  rex.exec(select_cmd, { timeout = 5 })

  if bid ~= "" and bid ~= "none" then
    rex.exec(with_srv({ "focus", "-s", sid, bid }), { timeout = 5 })
  else
    rex.exec(with_srv({ "window", "focus", "-s", sid, wid }), { timeout = 5 })
  end

  if target_layer and target_layer ~= "" and remote_srv ~= "" and remote_sid ~= "" then
    local close_args = rex.json.encode({ layer_id = target_layer })
    if close_args then
      rex.exec({ local_rex, "-S", remote_srv, "api", "call", "-s", remote_sid, "session.close_layer", close_args }, { timeout = 5 })
    end
  end
end

rex.on("terminal.title_changed", function(_ctx, ev)
  if ev.block_id ~= target_block or type(ev.title) ~= "string" then
    return
  end
  if ev.title:sub(1, #prefix) == prefix then
    run_switch(ev.title:sub(#prefix + 1))
    rex.stop(0)
  end
end)

rex.on("terminal.child_exited", function(_ctx, ev)
  if ev.block_id == target_block then
    rex.stop(0)
  end
end)

rex.on("block_closed", function(_ctx, ev)
  if ev.block_id == target_block then
    rex.stop(0)
  end
end)
]=]

  rex.exec.start({
    local_rex_bin,
    "-S", remote_server,
    "do",
    "-s", remote_session_id,
    "--for", "5m",
    "-e", watcher_lua,
    "block_id=" .. layer_block_id,
    "layer_id=" .. (layer_id or ""),
    "remote_server=" .. remote_server,
    "remote_session=" .. remote_session_id,
    "local_rex=" .. local_rex_bin,
    "prefix=" .. SWITCH_TITLE_PREFIX,
  }, { detach = true, stdout = false, stderr = false })
end

local function switch_entry_in_lua(ctx, entry, local_rex_bin)
  local is_remote = type(ctx.server) == "string" and ctx.server ~= ""
  local active_server = is_remote and ctx.server or "local"

  if is_remote and entry.server == "local" then
    if entry.layer_kind == "floating" and entry.layer_id ~= "none" then
      local layer_args = rex.json.encode({ layer_id = entry.layer_id, state = "normal", focus = true })
      if layer_args then
        rex.exec({ local_rex_bin, "api", "call", "-s", entry.session_id, "session.set_layer_state", layer_args }, { timeout = 5 })
      end
    end
    local select_cmd = { local_rex_bin }
    if entry.client_id ~= "" and entry.client_id ~= "none" then
      select_cmd[#select_cmd + 1] = "-C"
      select_cmd[#select_cmd + 1] = entry.client_id
    end
    select_cmd[#select_cmd + 1] = "do"
    select_cmd[#select_cmd + 1] = "session.select"
    select_cmd[#select_cmd + 1] = "session_id=" .. entry.session_id
    select_cmd[#select_cmd + 1] = "window_id=" .. entry.window_id
    rex.exec(select_cmd, { timeout = 5 })
    rex.exec({ local_rex_bin, "focus", "-s", entry.session_id, entry.block_id }, { timeout = 5 })
    return
  end

  local api = (entry.server == active_server) and rex or rex.server(entry.server)

  if entry.layer_kind == "floating" and entry.layer_id ~= "none" then
    api.session.set_layer_state({
      session_id = entry.session_id,
      layer_id = entry.layer_id,
      state = "normal",
      focus = true,
    })
  end

  api.session.focus_block({
    session_id = entry.session_id,
    block_id = entry.block_id,
  })

  if entry.server == active_server and ctx.client_id and ctx.client_id ~= "" then
    rex.client.queue("session.select", {
      session_id = entry.session_id,
      window_id = entry.window_id,
    })
  elseif entry.client_id ~= "" and entry.client_id ~= "none" then
    api.call("client.perform", {
      client_id = entry.client_id,
      action = "session.select",
      args = {
        session_id = entry.session_id,
        window_id = entry.window_id,
      },
    })
  end
end

local function run_fzf_switcher(ctx, entries, local_rex_bin, bounds, bg_color, preview)
  local rows = format_fzf_rows(entries)
  local rows_payload = table.concat(rows, "\n")
  local current_server = (type(ctx.server) == "string" and ctx.server ~= "" and ctx.server) or "local"

  local shell_script = [=[
rows_data="$1"
orig_sid="$2"
orig_bid="$3"
current_server="$4"
bg="$5"
switch_prefix="$6"
enable_preview="$7"

if [[ -z "$rows_data" ]]; then
  exit 0
fi

if ! command -v fzf >/dev/null 2>&1; then
  print -r -- "tab_switcher: fzf not found on PATH"
  printf "Press any key to close..."
  read -k 1 -s
  exit 1
fi

fzf_args=(
  --ansi
  --layout=reverse
  --border=none
  --prompt="Pane > "
  --delimiter=$'\t'
  --with-nth=8..
  --no-multi
  --color="bg:${bg},bg+:#3e4451,gutter:${bg},prompt:#61afef,pointer:#e06c75,hl:#e5c07b,hl+:#e5c07b,header:#5c6370"
)

if [[ "$enable_preview" == "1" ]]; then
  if [[ "$current_server" == "local" ]]; then
    preview_cmd='if [ {1} = "local" ]; then rex capture -s {3} -b {7} --trim 2>/dev/null; else rex -S {1} capture -s {3} -b {7} --trim 2>/dev/null; fi | tail -n 45'
  else
    export REX_SWITCHER_CUR_SRV="$current_server"
    preview_cmd='if [ {1} = "$REX_SWITCHER_CUR_SRV" ]; then rex capture -s {3} -b {7} --trim 2>/dev/null | tail -n 45; else printf "Cross-host preview unavailable (%s) from %s popup\n" {1} "$REX_SWITCHER_CUR_SRV"; fi'
  fi
  fzf_args+=(
    --preview="$preview_cmd"
    --preview-window="down:38%:wrap:border-top"
    --bind="ctrl-/:toggle-preview"
    --header="Enter: switch pane  │  Ctrl-/: toggle preview"
  )
else
  fzf_args+=(--header="Enter: switch pane")
fi

selection=$(printf '%s\n' "$rows_data" | fzf "${fzf_args[@]}")

if [[ -n "$selection" ]]; then
  IFS=$'\t' read -r target_srv target_cid target_sid target_wid target_lid target_lkind target_bid _rest <<< "$selection"
  if [[ -n "$target_sid" && -n "$target_wid" ]]; then
    # If running on a remote host and switching to a different host (e.g. back to the Mac),
    # signal the detached local watcher via OSC 0 title so the Mac executes the switch.
    if [[ "$current_server" != "local" && "$target_srv" != "$current_server" ]]; then
      printf '\033]0;%s%s|%s|%s|%s|%s|%s|%s\007' "$switch_prefix" "$target_srv" "$target_cid" "$target_sid" "$target_wid" "$target_lid" "$target_lkind" "$target_bid"
      sleep 0.3
      exit 0
    fi

    srv_args=()
    if [[ "$target_srv" != "local" && "$target_srv" != "$current_server" ]]; then
      srv_args=(-S "$target_srv")
    fi

    cid_args=()
    if [[ -n "$target_cid" && "$target_cid" != "none" ]]; then
      cid_args=(-C "$target_cid")
    fi

    if [[ "$target_lkind" == "floating" && -n "$target_lid" && "$target_lid" != "none" ]]; then
      rex "${srv_args[@]}" api call -s "$target_sid" session.set_layer_state "{\"layer_id\":\"${target_lid}\",\"state\":\"normal\",\"focus\":true}" >/dev/null 2>&1
    fi

    err_out=$(rex "${srv_args[@]}" "${cid_args[@]}" do session.select session_id="$target_sid" window_id="$target_wid" 2>&1)
    rc=$?

    if [[ -n "$target_bid" && "$target_bid" != "none" ]]; then
      rex "${srv_args[@]}" focus -s "$target_sid" "$target_bid" >/dev/null 2>&1
    else
      rex "${srv_args[@]}" window focus -s "$target_sid" "$target_wid" >/dev/null 2>&1
    fi

    if [[ $rc -ne 0 ]]; then
      print -r -- "$err_out"
      if [[ "$err_out" == *"Remote Control"* ]]; then
        print -r -- "Enable Remote Control in Rex Settings -> Server -> Client Info."
      fi
      printf "Press any key to close..."
      read -k 1 -s
    fi
  fi
else
  if [[ -n "$orig_bid" ]]; then
    rex focus ${orig_sid:+-s "$orig_sid"} "$orig_bid" >/dev/null 2>&1
  fi
fi
]=]

  local layer, err = rex.session.new_layer({
    bounds = bounds,
    focus = true,
    layout = rex.layout.block({
      flavor = "com.superlogical.terminal.shell",
      label = SELF_BLOCK_LABEL,
      options = {
        shell = "none",
        theme = {
          background = bg_color,
        },
        command = {
          "zsh",
          "-l",
          "-c",
          shell_script,
          SELF_PROCESS_NAME,
          rows_payload,
          ctx.session_id,
          ctx.block_id or "",
          current_server,
          bg_color,
          SWITCH_TITLE_PREFIX,
          preview and "1" or "0",
        },
      },
    }),
  })

  if not layer then
    error("tab_switcher: failed to create floating layer: " .. tostring(err), 0)
  end

  if current_server ~= "local" and layer.block_ids and layer.block_ids[1] then
    start_remote_switch_bridge(local_rex_bin, current_server, ctx.session_id, layer.layer_id, layer.block_ids[1])
  end

  return layer
end

local function build_pick_items(entries)
  local items = {}
  local limit = math.min(#entries, MAX_PICK_ITEMS)
  for i = 1, limit do
    local e = entries[i]
    local detail = e.status ~= "" and e.status or (e.is_current and "current" or nil)
    local subtitle = string.format("%s · %s · %s", e.machine, e.pwd, e.app)
    if e.ports and e.ports ~= "" then
      subtitle = subtitle .. " · " .. e.ports
    end
    items[i] = {
      id = tostring(i),
      title = string.format("%s › %s  %s", e.session_name, e.loc, e.title),
      subtitle = subtitle,
      detail = detail,
      icon = (e.server ~= "local") and "server" or "terminal",
    }
  end
  return items
end

-- Must be called directly from action `run` (not via pcall/xpcall or rex.invoke) so rex.ui.pick can pause.
local function run_switcher(ctx, ui_mode, preview, bounds, bg_color)
  if not ctx.session_id then
    error("tab_switcher: no active session", 0)
  end

  local local_rex_bin = find_local_rex_bin()
  local entries = collect_all_entries(ctx, local_rex_bin)
  if #entries == 0 then
    error("tab_switcher: no panes found", 0)
  end

  local want_pick = (ui_mode == "pick" or ui_mode == "auto")
  if want_pick then
    local items = build_pick_items(entries)
    local picked_id, why, detail = rex.ui.pick({
      title = "Switch Pane",
      placeholder = "Filter by machine, session, title, path, or app…",
      items = items,
    })
    if picked_id ~= nil then
      local idx = tonumber(picked_id)
      local entry = idx and entries[idx]
      if entry then
        switch_entry_in_lua(ctx, entry, local_rex_bin)
      end
      return
    end
    if why == "cancelled" or why == "timeout" then
      return
    end
    if why ~= "no_client" and why ~= "unsupported" then
      rex.log(
        "warn",
        "tab_switcher: rex.ui.pick unavailable ("
          .. tostring(why)
          .. (detail and (": " .. detail) or "")
          .. "); falling back to fzf"
      )
    end
  end

  return run_fzf_switcher(ctx, entries, local_rex_bin, bounds, bg_color, preview)
end

function M.setup(opts)
  opts = opts or {}
  local key = opts.key
  if key == nil then
    key = "ctrl+h>tab"
  end
  local palette_key = opts.palette_key
  local last_key = opts.last_key
  local bounds = opts.bounds or { 0.06, 0.10, 0.88, 0.78 }
  local bg_color = opts.bg_color or "#282c34"
  local default_ui = opts.ui or "fzf"
  local default_preview = (opts.preview ~= false)

  rex.action({
    name = "tab_switcher",
    title = "Switch Pane (fzf)",
    description = "Fuzzy search all panes/blocks across all connected machines by session, tab, title, directory, app, ports, and status",
    category = "Workflows",
    keywords = "tab window pane block split switch fzf cwd pwd directory session host machine port",
    args = {
      ui = "string?",
      preview = "boolean?",
    },
    run = function(ctx, args)
      args = args or {}
      local ui_mode = args.ui or default_ui
      local preview = (args.preview ~= nil) and args.preview or default_preview
      return run_switcher(ctx, ui_mode, preview, bounds, bg_color)
    end,
  })

  rex.action({
    name = "tab_switcher_palette",
    title = "Switch Pane (Palette)",
    description = "Search all panes/blocks across all connected machines using the native Command Palette picker",
    category = "Workflows",
    keywords = "tab window pane block split switch palette pick cwd pwd directory session host machine port",
    run = function(ctx)
      return run_switcher(ctx, "pick", default_preview, bounds, bg_color)
    end,
  })

  rex.action({
    name = "tab_switcher_last",
    title = "Switch to Previous Pane",
    description = "Jump back to the most recently focused pane across sessions and tabs",
    category = "Workflows",
    keywords = "last previous pane tab session back mru history",
    run = function(ctx)
      local res, err = rex.call("focus_history.reverse", {})
      if not res then
        error("tab_switcher_last: " .. tostring(err), 0)
      end
      if res.reversed and res.session_id and res.window_id then
        if ctx.client_id and ctx.client_id ~= "" then
          rex.client.queue("session.select", {
            session_id = res.session_id,
            window_id = res.window_id,
          })
        else
          local cid = resolve_target_client_id(rex, ctx.client_id)
          if cid ~= "" then
            rex.call("client.perform", {
              client_id = cid,
              action = "session.select",
              args = {
                session_id = res.session_id,
                window_id = res.window_id,
              },
            })
          end
        end
      end
      return res
    end,
  })

  if key and key ~= false then
    rex.bind(key, "tab_switcher")
  end
  if palette_key and palette_key ~= false then
    rex.bind(palette_key, "tab_switcher_palette")
  end
  if last_key and last_key ~= false then
    rex.bind(last_key, "tab_switcher_last")
  end
end

return M
