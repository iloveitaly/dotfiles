-- ~/.config/rex/plugins/prompt_jump.lua
-- Rex plugin to jump backwards/forwards between shell prompts or coding-harness
-- turns (agy, codex, claude) and yank the focused prompt/turn to clipboard.
--
-- Usage:
--   ctrl+h>b         Jump to the previous prompt or turn and enter `prompt_jump` mode
--   b (in mode)      Continue jumping back to earlier prompts/turns
--   f (in mode)      Jump forward to the next prompt/turn (or bottom)
--   y (in mode)      Copy the current prompt/turn (includes prompt/command; copies
--                    raw Markdown from native transcripts for agy/codex/claude) and exit
--   G (in mode)      Jump to bottom of scrollback and exit mode
--   q / Enter / Esc  Exit `prompt_jump` mode
--
-- Notes:
-- - Shell panes: scans Starship prompt lines (`❯` / `❮`) so jumping works out of
--   the box even when zsh does not emit OSC 133 markers. Falls back to Rex's
--   native `client.prompt.previous` / `client.prompt.next` if no Starship prompts
--   are found (or when `opts.shell_use_osc133 = true`).
-- - agy (primary screen): matches submitted user turn headers (`────` rule + `> ...`).
-- - codex (primary screen, e.g. `--no-alt-screen`): matches user turn lines (`› ...`).
-- - codex / other TUIs on alternate screen: Rex scrollback actions do not apply,
--   so `b` / `f` send `pageup` / `pagedown` via `pane.send_key`, and `y` matches
--   the visible turn on screen against Codex's rollout JSONL to copy Markdown.
-- - Rex does not currently expose per-client viewport scroll offset via API, so the
--   initial `ctrl+h>b` anchors from `client.scroll.top` + `client.scroll.lines`,
--   and subsequent `b` / `f` presses in mode use pure relative `client.scroll.lines`.

local M = {}

local TERMINAL = "com.superlogical.terminal"
local MAX_FORMAT_BYTES = 983040
local MAX_TOTAL_BYTES = 16 * 1024 * 1024
local STATE_FILE = "/tmp/rex-prompt-jump-state.json"

-- UTF-8 literals (Lua 5.1 patterns are byte-based)
local BOX_HORIZONTAL = "\226\148\128" -- U+2500 '─'
local CODEX_CHEVRON = "\226\128\186"  -- U+203A '›'
local NBSP = "\194\160"               -- U+00A0 non-breaking space

-- Embedded Python helper to extract the exact raw Markdown turn (full user prompt
-- + assistant Markdown response) from the active agy/codex/claude transcript via
-- rex-annotation's exact-PID binding resolver.
local EXTRACT_MARKDOWN_PY = [===[
import json
import os
import re
import sys

agent = sys.argv[1]
pid = int(sys.argv[2])
rex_session = sys.argv[3]
rex_block = sys.argv[4]
prompt_hint = sys.argv[5]
screen_hint = sys.argv[6]
rev_index = int(sys.argv[7])
json_mode = len(sys.argv) > 8 and sys.argv[8] == "--json"

data_home = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
integ_dir = os.path.join(data_home, "rex", "plugins", "arrokh", "rex-annotation", "integrations")
if not os.path.isdir(integ_dir):
    sys.stderr.write("rex-annotation integrations directory not found\n")
    sys.exit(2)

sys.path.insert(0, integ_dir)
import session_replies as sr

USER_REQ_RE = re.compile(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", re.S)
CODEX_SYNTHETIC_PREFIXES = (
    "# AGENTS.md instructions",
    "<environment_context>",
    "<permissions instructions>",
    "<collaboration_mode>",
    "<turn_aborted>",
    "<INSTRUCTIONS>",
)

def norm(text):
    return re.sub(r"\s+", " ", (text or "")).strip().lower()

def clean_text(raw):
    if not isinstance(raw, str):
        return ""
    return sr.ANSI_ESCAPE.sub("", raw.replace("\r\n", "\n").replace("\r", "\n")).strip()

def unwrap_user_request(raw):
    if not isinstance(raw, str):
        return ""
    m = USER_REQ_RE.search(raw)
    return clean_text(m.group(1) if m else raw)

def parse_agy_turns(path):
    turns = []
    cur = None
    with open(path, "r", encoding="utf-8") as stream:
        for raw_line in stream:
            line = raw_line.strip()
            if not line:
                continue
            d = json.loads(line)
            kind = d.get("type")
            if kind == "USER_INPUT":
                prompt = unwrap_user_request(d.get("content"))
                if not prompt:
                    continue
                if cur and not cur["responses"] and norm(cur["prompt"]) == norm(prompt):
                    cur["prompt"] = prompt
                else:
                    cur = {"prompt": prompt, "responses": []}
                    turns.append(cur)
            elif kind == "PLANNER_RESPONSE" and d.get("source") == "MODEL" and d.get("status") in (None, "DONE"):
                text = clean_text(d.get("content"))
                if not text:
                    continue
                if cur is None:
                    cur = {"prompt": "", "responses": []}
                    turns.append(cur)
                cur["responses"].append(text)
    return [{"prompt": t["prompt"], "response": "\n\n".join(t["responses"])} for t in turns]

def parse_codex_turns(path):
    turns = []
    cur = None
    with open(path, "r", encoding="utf-8") as stream:
        for raw_line in stream:
            line = raw_line.strip()
            if not line:
                continue
            d = json.loads(line)
            if d.get("type") != "response_item":
                continue
            payload = d.get("payload")
            if not isinstance(payload, dict) or payload.get("type") != "message":
                continue
            role = payload.get("role")
            content = payload.get("content") or []
            if role == "user":
                parts = [
                    b.get("text", "")
                    for b in content
                    if isinstance(b, dict) and b.get("type") in ("input_text", "text") and isinstance(b.get("text"), str)
                ]
                prompt = clean_text("\n".join(parts))
                if not prompt or prompt.startswith(CODEX_SYNTHETIC_PREFIXES):
                    continue
                cur = {"prompt": prompt, "finals": [], "other": []}
                turns.append(cur)
            elif role == "assistant":
                channel = payload.get("channel", d.get("channel"))
                if channel is not None and channel not in ("final", "commentary"):
                    continue
                phase = payload.get("phase", d.get("phase"))
                if phase is not None and phase not in ("final_answer", "partial_answer", "commentary", "final"):
                    continue
                parts = []
                for b in content:
                    if not isinstance(b, dict):
                        continue
                    bt = b.get("type")
                    val = b.get("text") if bt == "output_text" else (b.get("refusal") if bt == "refusal" else None)
                    if isinstance(val, str) and val.strip():
                        parts.append(val)
                text = clean_text("".join(parts))
                if not text:
                    continue
                if cur is None:
                    cur = {"prompt": "", "finals": [], "other": []}
                    turns.append(cur)
                if phase in ("final_answer", "final"):
                    cur["finals"].append(text)
                else:
                    cur["other"].append(text)
    out = []
    for t in turns:
        resp_parts = t["finals"] if t["finals"] else t["other"]
        out.append({"prompt": t["prompt"], "response": "\n\n".join(resp_parts)})
    return out

def parse_claude_turns(path):
    turns = []
    cur = None
    with open(path, "r", encoding="utf-8") as stream:
        for raw_line in stream:
            line = raw_line.strip()
            if not line:
                continue
            d = json.loads(line)
            if d.get("isSidechain") or d.get("teamName") or d.get("isMeta"):
                continue
            kind = d.get("type")
            msg = d.get("message")
            if not isinstance(msg, dict) or msg.get("isMeta"):
                continue
            content = msg.get("content")
            if kind == "user" and msg.get("role") == "user":
                prompt = ""
                if isinstance(content, str):
                    prompt = clean_text(content)
                elif isinstance(content, list):
                    has_tool_result = any(isinstance(b, dict) and b.get("type") == "tool_result" for b in content)
                    if not has_tool_result:
                        parts = [
                            b.get("text", "")
                            for b in content
                            if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str)
                        ]
                        prompt = clean_text("\n".join(parts))
                if prompt:
                    cur = {"prompt": prompt, "responses": []}
                    turns.append(cur)
            elif kind == "assistant" and msg.get("role") == "assistant" and isinstance(content, list):
                parts = [
                    b.get("text", "")
                    for b in content
                    if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str)
                ]
                text = clean_text("".join(parts))
                if text:
                    if cur is None:
                        cur = {"prompt": "", "responses": []}
                        turns.append(cur)
                    cur["responses"].append(text)
    return [{"prompt": t["prompt"], "response": "\n\n".join(t["responses"])} for t in turns]

def select_turn(turns):
    if not turns:
        return None
    n = len(turns)
    nhint = norm(prompt_hint)
    if nhint:
        matches = []
        for idx, t in enumerate(turns):
            np = norm(t["prompt"])
            if not np:
                continue
            if np.startswith(nhint) or nhint.startswith(np) or (len(nhint) >= 12 and nhint in np):
                matches.append(idx)
        if len(matches) == 1:
            return turns[matches[0]]
        if len(matches) > 1:
            if rev_index >= 0:
                best = min(matches, key=lambda idx: abs((n - 1 - idx) - rev_index))
                return turns[best]
            return turns[matches[-1]]

    nscreen = norm(screen_hint)
    if nscreen and len(nscreen) >= 12:
        for idx in range(n - 1, -1, -1):
            if nscreen in norm(turns[idx]["response"]):
                return turns[idx]

    if rev_index >= 0 and rev_index < n:
        return turns[n - 1 - rev_index]
    return turns[-1]

def format_turn_markdown(turn):
    prompt = (turn.get("prompt") or "").strip()
    response = (turn.get("response") or "").strip()
    parts = []
    if prompt:
        quoted = "\n".join(("> " + line) if line else ">" for line in prompt.splitlines())
        parts.append(quoted)
    if response:
        parts.append(response)
    return "\n\n".join(parts)

try:
    _, record = sr._current_or_recover_binding(pid, agent, rex_session, rex_block, allow_refresh=True)
    transcript_path = record["transcript_path"]
    if agent == "agy":
        turns = parse_agy_turns(transcript_path)
    elif agent == "codex":
        turns = parse_codex_turns(transcript_path)
    elif agent == "claude":
        turns = parse_claude_turns(transcript_path)
    else:
        sys.exit(3)
    chosen = select_turn(turns)
    if not chosen:
        sys.stderr.write("no turns found in transcript\n")
        sys.exit(4)
    markdown = format_turn_markdown(chosen)
    if not markdown:
        sys.stderr.write("selected turn was empty\n")
        sys.exit(5)
    if json_mode:
        sys.stdout.write("__REX_MD_START__" + json.dumps({"markdown": markdown}) + "__REX_MD_END__\n")
    else:
        sys.stdout.write(markdown)
except Exception as exc:
    sys.stderr.write(str(exc) + "\n")
    sys.exit(1)
]===]

local function show_toast(title, msg)
  local safe_msg = msg:gsub("\\", "\\\\"):gsub('"', '\\"')
  local safe_title = title:gsub("\\", "\\\\"):gsub('"', '\\"')
  rex.exec({
    "osascript", "-e",
    string.format('display notification "%s" with title "%s"', safe_msg, safe_title),
  })
end

local function copy_to_clipboard(text)
  local r, exec_err = rex.exec({ "pbcopy" }, { env = { LC_CTYPE = "UTF-8" }, stdin = text })
  if exec_err or not r or not r.ok then
    error("pbcopy failed: " .. tostring(exec_err or (r and r.stderr) or "no result"), 0)
  end
end

local function count_lines(text)
  if not text or text == "" then return 0 end
  local n = 1
  for _ in text:gmatch("\n") do
    n = n + 1
  end
  return n
end

local function load_all_state()
  local f = io.open(STATE_FILE, "r")
  if not f then return {} end
  local raw = f:read("*a")
  f:close()
  if not raw or raw == "" then return {} end
  local ok, decoded = pcall(rex.json.decode, raw)
  if ok and type(decoded) == "table" then
    return decoded
  end
  return {}
end

local function save_all_state(all)
  local ok, encoded = pcall(rex.json.encode, all)
  if not ok or not encoded then return end
  local tmp = STATE_FILE .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return end
  f:write(encoded)
  f:close()
  os.rename(tmp, STATE_FILE)
end

local function state_key(ctx)
  return tostring(ctx.client_id or "default") .. ":" .. tostring(ctx.block_id)
end

local function get_pane_state(ctx)
  local all = load_all_state()
  return all[state_key(ctx)]
end

local function set_pane_state(ctx, st)
  local all = load_all_state()
  all[state_key(ctx)] = st
  save_all_state(all)
end

-- Identify whether the pane is running agy, codex, claude, or a regular shell.
local function match_proc_entry(entry)
  if type(entry) ~= "table" then return nil end
  local fields = { entry.name, entry.argv0, entry.invoked_path, entry.script, entry.path }
  for _, v in ipairs(fields) do
    if type(v) == "string" and v ~= "" then
      local lower = v:lower()
      local base = lower:match("([^/]+)$") or lower
      base = base:gsub("^%-", "")
      if base == "agy" or lower:find("/antigravity", 1, true) then
        return "agy"
      end
      if base == "codex" or lower:find("/codex", 1, true) then
        return "codex"
      end
      if base == "claude" or lower:find("/claude", 1, true) then
        return "claude"
      end
    end
  end
  return nil
end

local function get_block(block_id)
  if block_id then
    return rex.block(block_id, TERMINAL)
  end
  return rex.block()
end

local function detect_harness_and_pid(blk)
  local proc = blk:process({})
  if type(proc) ~= "table" then return "shell", nil end

  local found = match_proc_entry(proc.foreground)
  if found then
    return found, proc.foreground and proc.foreground.pid or nil
  end

  for _, anc in ipairs(proc.ancestors or {}) do
    found = match_proc_entry(anc)
    if found then
      return found, anc.pid
    end
  end

  found = match_proc_entry(proc.child)
  if found then
    return found, proc.child and proc.child.pid or nil
  end

  return "shell", proc.foreground and proc.foreground.pid or nil
end

local function detect_harness(blk)
  local kind = detect_harness_and_pid(blk)
  return kind
end

local function get_terminal_screen(blk)
  local modes = blk:modes({})
  if modes and modes.screen == "alternate" then
    return "alternate"
  end
  return "primary"
end

local function get_terminal_size(blk)
  local sz, err = blk:size({})
  if not sz or not sz.rows then
    error(err or "prompt_jump: failed to read terminal size", 0)
  end
  return sz.rows, sz.columns or 80
end

local function read_terminal_lines(blk, unwrap, area)
  local fmt_args = {
    format = "text",
    trim = true,
    unwrap = unwrap == true,
    max_bytes = MAX_FORMAT_BYTES,
  }
  if area ~= nil then
    fmt_args.area = area
  end
  local res, err = blk:format(fmt_args)
  if not res or not res.content then
    error(err or "prompt_jump: failed to read terminal content", 0)
  end

  local content = res.content
  if res.id then
    local total = res.total or #content
    if total > MAX_TOTAL_BYTES then
      error("prompt_jump: terminal scrollback exceeds 16 MiB limit", 0)
    end
    local chunks = { content }
    local offset = #content
    while true do
      local part, berr = blk:blob_read({
        id = res.id,
        offset = offset,
        max_bytes = MAX_FORMAT_BYTES,
      })
      if not part or type(part.data) ~= "string" then
        error(berr or "prompt_jump: failed to read terminal blob", 0)
      end
      if #part.data > 0 then
        chunks[#chunks + 1] = part.data
        offset = offset + #part.data
      end
      if part.eof or #part.data == 0 then
        break
      end
    end
    content = table.concat(chunks)
  end

  local lines = {}
  for line in (content .. "\n"):gmatch("(.-)\r?\n") do
    lines[#lines + 1] = line
  end
  return lines
end

-- Read the wrapped terminal buffer (unwrap = false) so line numbers match
-- physical terminal rows 1:1.
local function read_wrapped_lines(blk, area)
  return read_terminal_lines(blk, false, area)
end

-- Helper: true when `line` consists exclusively of at least `min_chars` box-drawing `─`.
local function is_horizontal_rule(line, min_chars)
  if not line or #line < (min_chars * 3) then return false end
  if (#line % 3) ~= 0 then return false end
  return line:gsub(BOX_HORIZONTAL, "") == ""
end

local function find_agy_composer_top(lines)
  local n = #lines
  local rules_seen = 0
  for i = n, math.max(1, n - 20), -1 do
    if is_horizontal_rule(lines[i], 20) then
      rules_seen = rules_seen + 1
      if rules_seen == 2 then
        return i
      end
    end
  end
  return n + 1
end

-- Find 1-indexed target rows for Antigravity CLI (`agy`) turns.
-- Submitted turns always have a 60-char `─` divider on line `i - 1` followed by
-- `> <prompt>` at column 0 (assistant output is indented by 2+ spaces).
local function find_agy_turns(lines)
  local composer_top = find_agy_composer_top(lines)
  local targets = {}
  local limit = math.min(#lines, composer_top - 1)
  for i = 2, limit do
    if lines[i]:match("^> .") and is_horizontal_rule(lines[i - 1], 20) then
      targets[#targets + 1] = i - 1
    end
  end
  return targets
end

-- Find 1-indexed target rows for Codex CLI (`codex --no-alt-screen`) turns.
-- User turns begin at column 0 with `› <prompt>`.
local function find_codex_turns(lines)
  local n = #lines
  -- Skip the live bottom composer prompt (`› Ask Codex...` / draft above footer).
  local limit = math.max(0, n - 4)
  local targets = {}
  for i = 1, limit do
    local rest = lines[i]:match("^" .. CODEX_CHEVRON .. " (.+)$")
    if rest and rest:match("%S") then
      targets[#targets + 1] = math.max(1, i - 1)
    end
  end
  return targets
end

-- Find 1-indexed target rows for Claude Code (primary screen) turns.
local function find_claude_turns(lines)
  local n = #lines
  local limit = math.max(0, n - 5)
  local targets = {}
  for i = 1, limit do
    local line = lines[i]
    local rest = line:match("^❯ (.+)$") or line:match("^> (.+)$")
    if rest and rest:match("%S") then
      targets[#targets + 1] = math.max(1, i - 1)
    end
  end
  return targets
end

-- Match Starship prompt lines (`❯` / `❮`), matching the same rules as
-- copy_last_cmd.lua / copy_current_prompt.lua.
local function starship_prompt_command(line)
  for _, symbol in ipairs({ "❯", "❮" }) do
    local rest = line:match("^%s*" .. symbol .. "(.*)$")
    if rest and (rest == "" or rest:match("^%s") or rest:sub(1, 2) == NBSP) then
      if rest:sub(1, 2) == NBSP then rest = rest:sub(3) end
      return rest:match("^%s*(.-)%s*$"), symbol
    end

    local _, after = line:match("^(.-)" .. symbol .. "(" .. NBSP .. ".*)$")
    if after then
      return after:sub(3):match("^%s*(.-)%s*$"), symbol
    end
  end
  return nil, nil
end

local function find_shell_prompt_entries(lines)
  local non_empty = {}
  local all_prompts = {}
  for i = 1, #lines do
    local cmd, symbol = starship_prompt_command(lines[i])
    if cmd ~= nil then
      -- Starship prints a status line (directory/git branch) directly above `❯`.
      local status_row = (i > 1 and lines[i - 1]:match("%S")) and (i - 1) or i
      local entry = {
        status_row = status_row,
        prompt_row = i,
        cmd = cmd,
        symbol = symbol,
      }
      all_prompts[#all_prompts + 1] = entry
      if cmd ~= "" then
        non_empty[#non_empty + 1] = entry
      end
    end
  end
  return non_empty, all_prompts
end

local function find_shell_prompts(lines)
  local non_empty, all_prompts = find_shell_prompt_entries(lines)
  local chosen = (#non_empty > 0) and non_empty or all_prompts
  local targets = {}
  for i = 1, #chosen do
    targets[i] = chosen[i].status_row
  end
  return targets
end

local function find_targets(kind, lines)
  if kind == "agy" then
    return find_agy_turns(lines)
  elseif kind == "codex" then
    return find_codex_turns(lines)
  elseif kind == "claude" then
    return find_claude_turns(lines)
  else
    return find_shell_prompts(lines)
  end
end

local function scroll_from_top_to(row)
  rex.client.queue("client.scroll.top")
  if row > 1 then
    rex.client.queue("client.scroll.lines", { count = row - 1 })
  end
end

local function scroll_relative(delta)
  if delta ~= 0 then
    rex.client.queue("client.scroll.lines", { count = delta })
  end
end

-- Extract a clean first-line prompt hint for matching a terminal turn against
-- the harness's underlying JSONL transcript.
local function extract_harness_prompt_hint(kind, lines, target_row)
  local line
  if kind == "agy" then
    line = lines[target_row + 1] or lines[target_row] or ""
    return (line:gsub("^> ", "")):match("^%s*(.-)%s*$") or ""
  elseif kind == "codex" then
    local cand1 = lines[target_row] or ""
    local cand2 = lines[target_row + 1] or ""
    line = cand1:match("^" .. CODEX_CHEVRON .. " (.+)$") or cand2:match("^" .. CODEX_CHEVRON .. " (.+)$") or ""
    return line:match("^%s*(.-)%s*$") or ""
  elseif kind == "claude" then
    local cand1 = lines[target_row] or ""
    local cand2 = lines[target_row + 1] or ""
    line = cand1:match("^❯ (.+)$") or cand1:match("^> (.+)$")
      or cand2:match("^❯ (.+)$") or cand2:match("^> (.+)$") or ""
    return line:match("^%s*(.-)%s*$") or ""
  end
  return ""
end

-- Extract a visible non-UI text line from an alternate-screen pane (e.g. Codex)
-- to match against transcript assistant replies when the turn's `› ` header has
-- scrolled off the top of the viewport.
local function extract_alt_screen_hint(lines)
  local limit = math.max(1, #lines - 6)
  for i = 1, limit do
    local s = (lines[i] or ""):match("^%s*(.-)%s*$")
    if s and #s >= 20
      and not s:match("^" .. CODEX_CHEVRON)
      and not s:match("^• Hook ")
      and not s:match("^└ ")
      and not s:match("^▸ Worked for ")
      and not is_horizontal_rule(s, 10)
    then
      return s:sub(1, 120)
    end
  end
  return ""
end

local function extract_markdown_from_transcript(kind, pid, session_id, block_id, prompt_hint, screen_hint, rev_index, server)
  if not pid then return nil, "no foreground PID" end
  local is_remote = type(server) == "string" and server ~= ""
  local argv = {
    "python3", "-c", EXTRACT_MARKDOWN_PY,
    kind,
    tostring(pid),
    tostring(session_id or ""),
    tostring(block_id or ""),
    prompt_hint or "",
    screen_hint or "",
    tostring(rev_index or -1),
  }

  if is_remote then
    argv[#argv + 1] = "--json"
    local r, err = rex.exec.session(argv, { block = block_id, timeout = 10 })
    if err or not r or not r.ok or type(r.output) ~= "string" then
      return nil, tostring(err or (r and r.output) or "remote transcript lookup failed")
    end
    local raw_json = r.output:match("__REX_MD_START__(.-)__REX_MD_END__")
    if not raw_json then
      return nil, "remote transcript output missing JSON envelope"
    end
    -- Strip any terminal soft-wrap line breaks; JSON encodes real newlines as \n.
    local ok, decoded = pcall(rex.json.decode, (raw_json:gsub("[\r\n]+", "")))
    if not ok or type(decoded) ~= "table" or type(decoded.markdown) ~= "string" or decoded.markdown == "" then
      return nil, "remote transcript JSON decode failed"
    end
    return decoded.markdown, nil
  end

  local r, err = rex.exec(argv, { timeout = 5 })
  if err or not r or not r.ok or not r.stdout or r.stdout == "" then
    return nil, tostring(err or (r and r.stderr) or "transcript lookup failed")
  end
  return r.stdout, nil
end

-- Fallback: slice unwrapped terminal text for the focused harness turn when
-- native transcript markdown is unavailable (e.g., remote host or unbound session).
local function extract_harness_terminal_fallback(kind, lines, idx)
  local targets = find_targets(kind, lines)
  if #targets == 0 then return nil end
  local clamped = math.max(1, math.min(idx or #targets, #targets))
  local start_row = targets[clamped]
  if kind == "agy" and is_horizontal_rule(lines[start_row], 20) and start_row < #lines then
    start_row = start_row + 1
  end
  local end_row
  if clamped < #targets then
    end_row = targets[clamped + 1] - 1
  elseif kind == "agy" then
    end_row = find_agy_composer_top(lines) - 1
  else
    end_row = math.max(start_row, #lines - 4)
  end
  while end_row >= start_row and (lines[end_row] or ""):match("^%s*$") do
    end_row = end_row - 1
  end
  local out = {}
  for i = start_row, end_row do
    out[#out + 1] = lines[i]
  end
  if #out == 0 then return nil end
  return table.concat(out, "\n")
end

-- Extract a shell command + its output from unwrapped terminal lines for the
-- focused prompt index (matching copy_last_cmd.lua's clean formatting).
local function extract_shell_prompt_and_output(lines, target_idx, total_wrapped_targets)
  local non_empty, all_prompts = find_shell_prompt_entries(lines)
  local chosen = (#non_empty > 0) and non_empty or all_prompts
  if #chosen == 0 then
    error("prompt_jump: no shell prompt found in this pane", 0)
  end

  local idx
  if target_idx and total_wrapped_targets and #chosen == total_wrapped_targets then
    idx = target_idx
  elseif target_idx and total_wrapped_targets then
    local rev = total_wrapped_targets - target_idx
    idx = #chosen - rev
  else
    idx = #chosen
  end
  idx = math.max(1, math.min(idx, #chosen))

  local entry = chosen[idx]
  -- Bound output by the immediate next prompt (even if that next prompt is empty,
  -- such as the live trailing prompt at the bottom of the terminal).
  local end_row = #lines
  for i = 1, #all_prompts do
    if all_prompts[i].prompt_row > entry.prompt_row then
      end_row = all_prompts[i].status_row - 1
      break
    end
  end

  while end_row > entry.prompt_row and (lines[end_row] or ""):match("^%s*$") do
    end_row = end_row - 1
  end

  local header = (entry.cmd ~= "") and (entry.symbol .. " " .. entry.cmd) or entry.symbol
  local out = { header }
  for i = entry.prompt_row + 1, end_row do
    out[#out + 1] = lines[i]
  end
  return table.concat(out, "\n"), entry.cmd
end

function M.setup(opts)
  opts = opts or {}
  local key = (opts.key ~= nil) and opts.key or "ctrl+h>b"
  local mode_name = opts.mode or "prompt_jump"
  local shell_use_osc133 = opts.shell_use_osc133 == true

  rex.mode(mode_name, { exclusive = true })

  rex.action({
    name = "prompt_jump_prev",
    title = "Jump to Previous Prompt or Turn",
    description = "Jump back to the previous shell prompt or coding-harness turn (agy, codex)",
    category = "Navigation",
    keywords = "jump previous prompt command turn scrollback agy codex",
    args = {
      reset = "boolean?",
      enter_mode = "boolean?",
    },
    run = function(ctx, args)
      args = args or {}
      if not ctx.block_id then
        error("prompt_jump: no active pane", 0)
      end

      local reset = (args.reset ~= false)
      local enter_mode = (args.enter_mode == true)
      local blk = rex.block()
      local screen = get_terminal_screen(blk)
      local kind = detect_harness(blk)

      -- Alternate-screen TUIs (such as Codex's default fullscreen mode) own
      -- their own scroll buffer, so send PageUp directly to the program.
      if screen == "alternate" then
        rex.client.queue("pane.send_key", { key = "pageup" })
        set_pane_state(ctx, { block_id = ctx.block_id, screen = "alternate", kind = kind })
        if enter_mode then
          rex.client.queue("client.mode.enter", { name = mode_name })
        end
        return
      end

      -- Optional native OSC 133 mode for shells.
      if kind == "shell" and shell_use_osc133 then
        rex.client.queue("client.prompt.previous")
        set_pane_state(ctx, { block_id = ctx.block_id, screen = "primary", kind = kind, osc133 = true })
        if enter_mode then
          rex.client.queue("client.mode.enter", { name = mode_name })
        end
        return
      end

      -- Continuing backwards inside `prompt_jump` mode: use cached targets and
      -- pure relative scrolling so there is no jump-to-top flicker.
      if not reset then
        local st = get_pane_state(ctx)
        if st and st.block_id == ctx.block_id then
          if st.osc133 then
            rex.client.queue("client.prompt.previous")
            return
          end
          if type(st.targets) == "table" and #st.targets > 0 and type(st.index) == "number" then
            if st.index <= 1 then
              return
            end
            local next_idx = st.index - 1
            local next_top = st.targets[next_idx]
            local delta = next_top - (st.current_top or next_top)
            scroll_relative(delta)
            st.index = next_idx
            st.current_top = next_top
            set_pane_state(ctx, st)
            return
          end
        end
      end

      -- Fresh scan on initial `ctrl+h>b` (or if state was missing/stale).
      local rows = get_terminal_size(blk)
      local lines = read_wrapped_lines(blk)
      local total_lines = #lines
      local bottom_top = math.max(1, total_lines - rows + 1)

      local targets = find_targets(kind, lines)

      -- If this is a shell pane without Starship prompt markers (e.g. remote host
      -- or fish/nu with OSC 133), delegate to Rex's native prompt jump.
      if kind == "shell" and #targets == 0 then
        rex.client.queue("client.prompt.previous")
        set_pane_state(ctx, { block_id = ctx.block_id, screen = "primary", kind = kind, osc133 = true })
        if enter_mode then
          rex.client.queue("client.mode.enter", { name = mode_name })
        end
        return
      end

      if total_lines <= rows then
        -- Entire buffer already fits inside the visible viewport; still record
        -- the latest turn and enter mode so `y` can yank it cleanly.
        if #targets > 0 then
          set_pane_state(ctx, {
            block_id = ctx.block_id,
            screen = "primary",
            kind = kind,
            targets = targets,
            index = #targets,
            current_top = 1,
            total_lines = total_lines,
            rows = rows,
          })
          if enter_mode then
            rex.client.queue("client.mode.enter", { name = mode_name })
          end
        end
        return
      end

      -- Pick the newest prompt/turn strictly above the bottom live viewport so
      -- the jump is guaranteed to move the screen and avoid bottom clamping.
      local start_idx = nil
      for j = #targets, 1, -1 do
        if targets[j] < bottom_top then
          start_idx = j
          break
        end
      end

      if not start_idx then
        -- All detected turns are already visible on screen; reveal scrollback top.
        rex.client.queue("client.scroll.top")
        set_pane_state(ctx, {
          block_id = ctx.block_id,
          screen = "primary",
          kind = kind,
          targets = (#targets > 0) and targets or { 1 },
          index = 1,
          current_top = 1,
          total_lines = total_lines,
          rows = rows,
        })
        if enter_mode then
          rex.client.queue("client.mode.enter", { name = mode_name })
        end
        return
      end

      local target_top = targets[start_idx]
      scroll_from_top_to(target_top)
      set_pane_state(ctx, {
        block_id = ctx.block_id,
        screen = "primary",
        kind = kind,
        targets = targets,
        index = start_idx,
        current_top = target_top,
        total_lines = total_lines,
        rows = rows,
      })

      if enter_mode then
        rex.client.queue("client.mode.enter", { name = mode_name })
      end
    end,
  })

  rex.action({
    name = "prompt_jump_next",
    title = "Jump to Next Prompt or Turn",
    description = "Jump forward to the next shell prompt or coding-harness turn",
    category = "Navigation",
    keywords = "jump next prompt command turn scrollback agy codex",
    run = function(ctx)
      if not ctx.block_id then
        error("prompt_jump: no active pane", 0)
      end

      local screen = get_terminal_screen(rex.block())
      if screen == "alternate" then
        rex.client.queue("pane.send_key", { key = "pagedown" })
        return
      end

      local st = get_pane_state(ctx)
      if not st or st.block_id ~= ctx.block_id then
        rex.client.queue("client.prompt.next")
        return
      end
      if st.osc133 then
        rex.client.queue("client.prompt.next")
        return
      end

      local targets = st.targets or {}
      local bottom_top = math.max(1, (st.total_lines or 1) - (st.rows or 1) + 1)
      local next_idx = (st.index or #targets) + 1

      if next_idx <= #targets and targets[next_idx] < bottom_top then
        local next_top = targets[next_idx]
        local delta = next_top - (st.current_top or next_top)
        scroll_relative(delta)
        st.index = next_idx
        st.current_top = next_top
        set_pane_state(ctx, st)
      else
        rex.client.queue("client.scroll.bottom")
        st.index = #targets + 1
        st.current_top = bottom_top
        set_pane_state(ctx, st)
      end
    end,
  })

  rex.action({
    name = "prompt_jump_yank",
    title = "Copy Current Prompt or Turn",
    description = "Copy the focused shell command+output or coding-harness turn (as Markdown) to clipboard",
    category = "Navigation",
    keywords = "copy yank prompt command turn markdown agy codex clipboard",
    run = function(ctx)
      if not ctx.block_id then
        error("prompt_jump: no active pane", 0)
      end

      local blk = rex.block()
      local screen = get_terminal_screen(blk)
      local kind, pid = detect_harness_and_pid(blk)
      local st = get_pane_state(ctx)
      if st and st.block_id ~= ctx.block_id then
        st = nil
      end

      if kind == "agy" or kind == "codex" or kind == "claude" then
        local active_area = (screen == "alternate") and { from = { tag = "active", x = 0, y = 0 } } or nil
        local wrapped = read_wrapped_lines(blk, active_area)
        local prompt_hint = ""
        local screen_hint = ""
        local rev_index = -1
        local focused_idx = nil

        if screen == "alternate" then
          -- On alternate screen (e.g. Codex fullscreen), pick the topmost visible
          -- turn header on screen; if none is visible (long reply fills viewport),
          -- match visible response text against the transcript.
          local visible_targets = find_targets(kind, wrapped)
          if #visible_targets > 0 then
            prompt_hint = extract_harness_prompt_hint(kind, wrapped, visible_targets[1])
          else
            screen_hint = extract_alt_screen_hint(wrapped)
          end
        else
          local targets = (st and type(st.targets) == "table" and #st.targets > 0)
            and st.targets
            or find_targets(kind, wrapped)
          if #targets > 0 then
            focused_idx = (st and type(st.index) == "number") and st.index or #targets
            focused_idx = math.max(1, math.min(focused_idx, #targets))
            prompt_hint = extract_harness_prompt_hint(kind, wrapped, targets[focused_idx])
            rev_index = #targets - focused_idx
          end
        end

        local markdown = extract_markdown_from_transcript(
          kind, pid, ctx.session_id, ctx.block_id,
          prompt_hint, screen_hint, rev_index, ctx.server
        )

        if markdown and markdown ~= "" then
          copy_to_clipboard(markdown)
          show_toast("Rex", string.format("Copied %s turn as Markdown (%d lines)", kind, count_lines(markdown)))
          rex.client.queue("client.mode.exit")
          return
        end

        -- Fallback to unwrapped terminal text if transcript lookup was unavailable.
        local unwrapped = read_terminal_lines(blk, true, active_area)
        local fallback = extract_harness_terminal_fallback(kind, unwrapped, focused_idx)
        if not fallback or fallback == "" then
          error("prompt_jump: could not extract " .. kind .. " turn", 0)
        end
        copy_to_clipboard(fallback)
        show_toast("Rex", string.format("Copied %s turn as text (%d lines)", kind, count_lines(fallback)))
        rex.client.queue("client.mode.exit")
        return
      end

      -- Shell pane: copy the focused prompt/command and its output from unwrapped lines.
      local unwrapped = read_terminal_lines(blk, true)
      local target_idx = (st and type(st.index) == "number") and st.index or nil
      local total_targets = (st and type(st.targets) == "table") and #st.targets or nil
      local text, cmd = extract_shell_prompt_and_output(unwrapped, target_idx, total_targets)
      copy_to_clipboard(text)

      local preview = (cmd and cmd ~= "") and cmd or "prompt"
      if #preview > 40 then
        preview = preview:sub(1, 37) .. "..."
      end
      show_toast("Rex", string.format("Copied '%s' (%d lines)", preview, count_lines(text)))
      rex.client.queue("client.mode.exit")
    end,
  })

  rex.action({
    name = "prompt_jump_bottom",
    title = "Jump to Bottom and Exit Prompt Jump Mode",
    description = "Scroll back to live terminal output and leave prompt_jump mode",
    category = "Navigation",
    keywords = "scroll bottom live exit prompt jump",
    run = function(ctx)
      if ctx.block_id then
        local screen = get_terminal_screen(rex.block())
        if screen == "primary" then
          rex.client.queue("client.scroll.bottom")
        end
        set_pane_state(ctx, nil)
      end
      rex.client.queue("client.mode.exit")
    end,
  })

  if key and key ~= false then
    rex.bind(key, "prompt_jump_prev", { reset = true, enter_mode = true })
  end

  rex.bind(mode_name .. "/b", "prompt_jump_prev", { reset = false, enter_mode = false })
  rex.bind(mode_name .. "/f", "prompt_jump_next")
  rex.bind(mode_name .. "/y", "prompt_jump_yank")
  rex.bind(mode_name .. "/shift+g", "prompt_jump_bottom")
  rex.bind(mode_name .. "/q", "client.mode.exit")
  rex.bind(mode_name .. "/enter", "client.mode.exit")
end

-- Exposed for testing/debugging via `rex do`.
M._detect_harness = function(_sid, bid) return detect_harness(get_block(bid)) end
M._detect_harness_and_pid = function(_sid, bid) return detect_harness_and_pid(get_block(bid)) end
M._find_targets = find_targets
M._read_wrapped_lines = function(_sid, bid, area) return read_wrapped_lines(get_block(bid), area) end
M._read_terminal_lines = function(_sid, bid, unwrap, area) return read_terminal_lines(get_block(bid), unwrap, area) end
M._extract_harness_prompt_hint = extract_harness_prompt_hint
M._extract_markdown_from_transcript = extract_markdown_from_transcript
M._extract_shell_prompt_and_output = extract_shell_prompt_and_output

return M
