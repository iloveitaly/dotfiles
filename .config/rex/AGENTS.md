# Rex: Agent Guidelines & Conventions

Rex is the Superlogical terminal multiplexer. This directory holds its Lua config: `init.lua` auto-loads every module in `plugins/`.

## Repository Layout & Deployment

- `init.lua` puts `plugins/` on `package.path` and calls `require(<name>).setup()` for every local `<name>.lua` file in `plugins/`.
- `~/.config/rex` is a **real directory, not a symlink** to `~/dotfiles/.config/rex`. After editing a file in dotfiles, copy it to `~/.config/rex/` (or run `just sync`) before reloading, or Rex keeps running the old version.
- External plugins are managed by **[Amber](https://github.com/rawnly/amber)** (`~/.local/share/rex/amber`, checkouts in `~/.local/share/rex/plugins/`, lockfile at `~/.config/rex/amber-lock.json`), declared in `init.lua`, and bootstrapped/updated via `just install-rex` and `just upgrade` (macOS; Linux hosts only install the `rex` server):
  - `iloveitaly/rex-extrakto`
  - `iloveitaly/rex-process-tree`
  - `iloveitaly/rex-antigravity-resume` (local Amber plugin at `~/.local/share/rex/plugins/iloveitaly/rex-antigravity-resume`; registers `resume.trust.agy` and manages the OSC 7577 hook in `~/.gemini/config/hooks.json`)
  - `iloveitaly/rex-activitywatch` (registers `activitywatch_*` actions and ships the event-driven `scripts/watcher.lua` daemon managed via `install/mise/macos.toml`)
  - `xeind/rex-fingers` (compiled on install/update via `zsh -l -c 'go build -o bin/rex-fingers .'`)
  - `DeepanshuMishraa/leaf` (installs the matching prebuilt `leaf` binary to `~/.local/bin` via `site/public/install.sh`)
  - `arrokh/rex-annotation` (local Amber plugin at `~/.local/share/rex/plugins/arrokh/rex-annotation`, adapted with `lua/rex-annotation/init.lua` and Antigravity `agy` harness support, bound to `ctrl+h>r`)

## Writing a Plugin

Each plugin returns a module with `setup(opts)` that defines one named action and binds a key to it:

```lua
local M = {}

function M.setup(opts)
  opts = opts or {}
  local key = opts.key or "ctrl+h>x"

  rex.action({
    name = "my_action",          -- lowercase, digits, underscores; no dots
    title = "My Action",         -- shown in the command palette
    category = "Workflows",
    run = function(ctx)
      if not ctx.block_id then error("my_action: no active pane", 0) end
      -- ...
    end,
  })

  if key then rex.bind(key, "my_action") end
end

return M
```

- **Prefix:** Personal bindings live under the `ctrl+h>` sequence, matching the tmux prefix in `~/.tmux.conf`. Run `rex keymap` to see which keys are taken.
- **Uppercase keys:** Write `ctrl+h>shift+y`, not `ctrl+h>Y`. Rex normalizes `Y` to `y`, which silently collides with the lowercase binding.
- **Errors:** `rex.session.*` and `rex.block.call` return `nil, err` on failure instead of raising. Check the result and call `error(msg, 0)` so the message reaches the user.
- **Notifications:** Rex has no native toast API. Use `osascript -e 'display notification ...'` via `rex.exec` (see `copy_last_cmd.lua`).
- **Clipboard:** `rex.exec({ "pbcopy" }, { env = { LC_CTYPE = "UTF-8" }, stdin = text })`. The `LC_CTYPE` keeps non-ASCII text intact under the daemon's environment.

## Shell Execution for Blocks & Layers

Run subcommands and floating-pane programs with a **non-interactive login zsh** (`zsh -l -c`), never `/bin/sh` or `zsh -i`.

- **Speed:** `zsh -l -c` starts in about 10 ms; `zsh -i` takes 75–95 ms because it loads `~/.zshrc` (completions, prompt, plugins).
- **Correct environment:** `~/.zshenv` returns early only for interactive shells. Non-interactive shells continue on to source `~/.config/mbianco/path` and activate `mise` shims.
- **Process identity:** `/bin/sh` on macOS is Bash 3.2, so Rex's process API and activity sidebar report `bash` instead of the real program.

### Floating Layer Template

```lua
local layer, err = rex.session.new_layer({
  bounds = { 0.05, 0.05, 0.9, 0.9 },   -- x, y, w, h as fractions of the window
  focus = true,
  layout = rex.layout.block({
    flavor = "com.superlogical.terminal.shell",
    label = "<label>",
    options = {
      shell = "none",                  -- command already invokes zsh -l -c
      theme = { background = "#282c34" },
      command = {
        "zsh", "-l", "-c",
        [[<command> "$1" "$2"]],
        "<process-name>",               -- becomes $0
        ctx.session_id, ctx.block_id,   -- become $1, $2
      },
    },
  }),
})
if not layer then error("my_action: " .. tostring(err), 0) end
```

- **Pass values as positional arguments** (`$1`, `$2`, …), not by splicing them into the script string. That avoids quoting bugs with paths and IDs.
- **Avoid double login shells:** Set `shell = "none"` when `command` invokes `zsh -l -c` directly, otherwise Rex wraps it in an extra login shell.
- **Automatic focus return:** On Rex Server 1.0.2-preview.1+, closing a pane or layer on program exit restores focus to the previously focused pane automatically (no trailing `rex focus` needed).
- **Clean up temp files** with `trap 'rm -f "$tmp"' EXIT INT TERM`.

## Current Rex Architecture Notes

- **Target the latest Rex API/features:** Always write config and plugins using the latest documented Rex API and features, even if the currently running server or `rex` binary on `PATH` is on an older version. Do not downgrade code or add legacy compatibility guards for older server versions; flag if the server needs to be updated/restarted instead.
- **Home-server vs session-host execution:** `init.lua` actions run on the local home server. When an action is triggered on a remote host (`ctx.server` set), `rex.session.*`, `rex.block`, `rex.block.call`, and `rex.call` target `ctx.server`, while `rex.exec` runs locally on the home server. Use `rex.exec.session(argv, opts)` (e.g. `{ block = ctx.block_id }`) to run a command on the session's host with its shell `PATH` and pane cwd.
- **Block handles (`rex.block`):** Prefer `local b = rex.block()` (current pane) or `rex.block(block_id, "com.superlogical.terminal")` (full block IDs resolve across sessions; `rex.server(label).block(...)` targets another server) and call colon methods (`b:modes{}`, `b:pwd{}`, `b:process{}`, `b:format{...}`) instead of repeating `rex.block.call` with explicit IDs.
- **Session inference via `REX_BLOCK`:** Rex sets `REX_BLOCK` (not `REX_SESSION`) in terminals; CLI commands infer the session automatically when `-s` is omitted.
- **Native Command Palette (`rex.ui.pick` / `rex.ui.input`):** Must be called directly from `run` (or a direct helper), never through `pcall`/`xpcall` or `rex.invoke`.
- **Client actions, ports, status & history:** Use `rex.client.queue` (runs after `run` returns) or `rex.client.perform{ action = ..., args = ... }` (waits synchronously for the client, auto-filling `client_id` from `ctx.client_id`), `rex.session.set_layer_state` (with `focus = true`) for floating layer restoration, `tiled_zoomed_block_id` alongside `zoomed_block_id` on `session.view`, `program_status` / `ports` / `modes` on `com.superlogical.terminal`, `client.navigate.back` / `client.navigate.forward` (or `focus_history.reverse`) for MRU jumps, `client.key_hints.show` for on-demand key sequence hints (`ctrl+h>?`), and `rex.set("resume.trust.*", ...)` in `init.lua` for Program Resume.
- **Atomic terminal input:** Use `com.superlogical.terminal.input` (`parts = { { paste = text }, { key = "enter" } }`) in Lua or `rex send --submit` from the CLI to paste and submit atomically regardless of bracketed paste mode.
- **Built-in remote open:** Use `rex open <url|file>` (or `rex-open`) to open URLs, port-forwarded `localhost` / OAuth callback links, and files on the connected Rex app. Rex terminals automatically set `BROWSER=rex-open` unless `BROWSER` is already set (or `REX_BROWSER=off` in the server env).
- **Bundled CLI path:** On macOS, the Rex.app CLI lives at `/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex` (added to `PATH` in `.config/mbianco/path`).

### PATH & Tool Resolution

Because blocks run through `zsh -l -c`, the full user `PATH` (Homebrew, `~/.local/bin`, `mise` shims for `fzf`, `nvim`, etc.) resolves automatically.

- Do not hardcode, prepend, or pass custom `PATH` strings inside plugins.
- Do not set `options.path_prepend` in block layouts.
- `rex server start` does not need `--env PATH=...` overrides.

To check that a tool resolves the way Rex will see it:

```zsh
env -i HOME="$HOME" USER="$USER" TERM=xterm-256color zsh -l -c 'which fzf mise nvim'
```

### Floating Pane Styling

Floating layers have a transparent backdrop by default. Always set `options.theme = { background = "<hex>" }`, and give TUI tools matching colors (e.g. `fzf --color=bg:<hex>,bg+:<hex>,gutter:<hex>`) so the pane underneath doesn't show through.

## Reading Terminal Content

- **Live screen only (fast):** Pass `area = { from = { tag = "active", x = 0, y = 0 } }` (optionally `to = "cursor"`) to `b:format{ ... }` so Rex doesn't serialize full scrollback when only visible content is needed.
- **Large scrollback:** In a shell script inside the layer, prefer `rex capture -s "$1" -b "$2" --trim > "$tmp"`. Calling `b:format{ ... }` from Lua fails with `too_large` once output passes about 960 KiB unless you page it with `max_bytes` and `blob_read`.
- **Small reads in Lua** (last command, title) are fine with `b:format{ format = "text", trim = true, unwrap = true }` (add `max_bytes` + `blob_read` for unbounded scrollback).
- **Formats:** `text` is plain, `html` keeps styling and `<a href>` links, and `vt` keeps raw escape sequences (including OSC 8 hyperlinks).
- **Alternate screen:** Full-screen programs (nvim, Claude Code, lazygit) have no scrollback, so capture returns only the visible screen. Check `b:modes{}.screen == "alternate"` to detect full-screen programs without waking an idle terminal.
- **Working directory:** `pwd` is empty unless the shell emits OSC 7. Fall back to `process` → `foreground.cwd` (see `copy_pwd.lua`).

## Finding API Details

- **Superlogical MCP** (`search_docs`, `read_doc`, `search_feedback`, `search_changelog`): docs and community threads. Check feedback before building a workaround; someone may have already posted one.
- `rex api describe <method> --json`: exact arguments for a server method such as `session.new_layer`.
- `rex block types --json`: terminal block methods and the full `options_schema` for `com.superlogical.terminal.shell`.
- Docs also accept `.md` URLs, e.g. `curl -s https://www.superlogical.com/rex/docs/reference/lua.md`.

## Validation

After every change:

```zsh
cp ~/dotfiles/.config/rex/<file> ~/.config/rex/<file>   # sync first
rex config check                                       # parse errors, binding count
rex config reload                                      # apply
rex keymap                                             # confirm the binding and its source line
```

Try an action against a specific pane without pressing keys:

```zsh
rex do -b "$REX_BLOCK" <action_name>
rex do -b "$REX_BLOCK" -e 'return rex.block.call("com.superlogical.terminal", "pwd", {})' --json
```

Find session and block IDs with `rex ls --json` and `rex block ls --json`.
