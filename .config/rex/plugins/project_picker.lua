-- ~/.config/rex/plugins/project_picker.lua
-- Rex plugin to fuzzy-pick a project/directory from zoxide + gfold cache and open it in a new split

local M = {}

function M.setup(opts)
  opts = opts or {}
  local key = opts.key
  if key == nil then
    key = "ctrl+h>g"
  end
  local bounds = opts.bounds or { 0.08, 0.12, 0.84, 0.74 }
  local bg_color = opts.bg_color or "#282c34"
  local preview = (opts.preview ~= false)

  local shell_script = [=[
orig_sid="$1"
orig_bid="$2"
bg="$3"
enable_preview="$4"

for cmd in fzf python3 rex; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    print -r -- "project_picker: $cmd not found on PATH"
    printf "Press any key to close..."
    read -k 1 -s
    exit 1
  fi
done

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rex-project-picker.XXXXXX") || exit 1
trap 'rm -rf "$tmp_dir"' EXIT INT TERM

cat <<'PYEOF' > "$tmp_dir/list.py"
import json
import os
import shutil
import subprocess
import sys
import tempfile

home = os.path.expanduser("~")
cache_home = os.environ.get("XDG_CACHE_HOME") or os.path.join(home, ".cache")
cache_file = os.path.join(cache_home, "gfold", "repos.json")


def normalize(p):
    p = os.path.normpath(p)
    return p if p == "/" else p.rstrip("/")


def refresh_gfold():
    gfold_bin = shutil.which("gfold") or os.path.join(home, ".local", "bin", "gfold")
    if not gfold_bin or not os.access(gfold_bin, os.X_OK):
        return
    try:
        res = subprocess.run(
            [gfold_bin, "-qqq", "-d", "json"],
            capture_output=True,
            text=True,
            timeout=15,
        )
        if res.returncode != 0 or not res.stdout.strip():
            return
        data = json.loads(res.stdout)
        if not isinstance(data, list):
            return
        os.makedirs(os.path.dirname(cache_file), exist_ok=True)
        fd, tmp_path = tempfile.mkstemp(dir=os.path.dirname(cache_file), prefix=".repos.")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(res.stdout)
            os.replace(tmp_path, cache_file)
        except Exception:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
    except Exception:
        pass


if "--refresh" in sys.argv[1:]:
    refresh_gfold()

entries = {}

zoxide_bin = shutil.which("zoxide")
if zoxide_bin:
    try:
        res = subprocess.run(
            [zoxide_bin, "query", "--list", "--score"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        if res.returncode == 0:
            for line in res.stdout.splitlines():
                stripped = line.strip()
                if not stripped:
                    continue
                parts = stripped.split(None, 1)
                if len(parts) != 2:
                    continue
                try:
                    score = float(parts[0])
                except ValueError:
                    continue
                path = normalize(parts[1])
                if not os.path.isdir(path):
                    continue
                entries[path] = {
                    "score": score,
                    "in_zoxide": True,
                    "in_git": os.path.exists(os.path.join(path, ".git")),
                    "branch": "",
                }
    except Exception:
        pass

if os.path.isfile(cache_file):
    try:
        with open(cache_file, "r", encoding="utf-8") as f:
            repos = json.load(f)
        if isinstance(repos, list):
            for item in repos:
                if not isinstance(item, dict):
                    continue
                parent = item.get("parent")
                name = item.get("name")
                if not parent or not name:
                    continue
                path = normalize(os.path.join(parent, name))
                if not os.path.isdir(path):
                    continue
                branch = (item.get("branch") or "").replace("\t", " ").replace("\n", " ")
                if path in entries:
                    entries[path]["in_git"] = True
                    entries[path]["branch"] = branch
                else:
                    entries[path] = {
                        "score": 0.0,
                        "in_zoxide": False,
                        "in_git": True,
                        "branch": branch,
                    }
    except Exception:
        pass


git_roots = {path for path, info in entries.items() if info["in_git"]}


def find_enclosing_git_root(path):
    cur = path
    while True:
        parent = os.path.dirname(cur)
        if parent == cur:
            return None
        if parent in git_roots:
            return parent
        cur = parent


for path in list(entries.keys()):
    info = entries[path]
    if info["in_git"]:
        continue
    root = find_enclosing_git_root(path)
    if root is not None:
        if info["in_zoxide"]:
            entries[root]["in_zoxide"] = True
            entries[root]["score"] = max(entries[root]["score"], info["score"])
        del entries[path]


def format_display(path):
    if path == home:
        return "~"
    if path.startswith(home + "/"):
        return "~" + path[len(home):]
    return path


zoxide_items = [
    (path, info) for path, info in entries.items() if info["in_zoxide"]
]
zoxide_items.sort(key=lambda kv: (-kv[1]["score"], kv[0]))

git_only_items = [
    (path, info) for path, info in entries.items() if not info["in_zoxide"]
]
git_only_items.sort(key=lambda kv: format_display(kv[0]).lower())

for path, info in zoxide_items + git_only_items:
    safe_path = path.replace("\t", " ").replace("\n", " ")
    if info["in_git"] and info["in_zoxide"]:
        badge = "\033[32mgit\033[0m"
    elif info["in_git"]:
        badge = "\033[36mgit\033[0m"
    else:
        badge = "\033[90mdir\033[0m"
    display = format_display(safe_path)
    branch = f"\033[90m{info['branch']}\033[0m" if info["branch"] else ""
    print(f"{safe_path}\t{badge}\t{display}\t{branch}")
PYEOF

fzf_args=(
  --ansi
  --layout=reverse
  --border=none
  --scheme=path
  --delimiter=$'\t'
  --with-nth=2..
  --nth=2
  --no-multi
  --expect=ctrl-s,ctrl-t
  --prompt="Project > "
  --color="bg:${bg},bg+:#3e4451,gutter:${bg},prompt:#61afef,pointer:#e06c75,hl:#e5c07b,hl+:#e5c07b,header:#5c6370"
  --bind="ctrl-r:change-prompt(Refreshing repos… > )+reload(python3 \"$tmp_dir/list.py\" --refresh)+change-prompt(Project > )"
)

if [[ "$enable_preview" == "1" ]]; then
  preview_cmd='p={1}; printf "\033[1m%s\033[0m\n\n" "$p"; if [ -e "$p/.git" ]; then git -C "$p" status -sb 2>/dev/null | head -n 15; echo; fi; if command -v eza >/dev/null 2>&1; then eza --color=always --icons --group-directories-first -a -L 1 "$p" 2>/dev/null; else ls -la "$p"; fi'
  fzf_args+=(
    --preview="$preview_cmd"
    --preview-window="down:38%:wrap:border-top"
    --bind="ctrl-/:toggle-preview"
    --header="Enter: split right  │  Ctrl-S: split below  │  Ctrl-T: new tab  │  Ctrl-R: refresh repos  │  Ctrl-/: preview"
  )
else
  fzf_args+=(
    --header="Enter: split right  │  Ctrl-S: split below  │  Ctrl-T: new tab  │  Ctrl-R: refresh repos"
  )
fi

python3 "$tmp_dir/list.py" | fzf "${fzf_args[@]}" > "$tmp_dir/out"
fzf_rc=${pipestatus[2]}

case $fzf_rc in
  0) ;;
  1|130) exit 0 ;;
  *)
    print -r -- "project_picker: fzf exited with status $fzf_rc"
    printf "Press any key to close..."
    read -k 1 -s
    exit "$fzf_rc"
    ;;
esac

exec 3< "$tmp_dir/out"
IFS= read -r key <&3 || true
IFS= read -r row <&3 || true
exec 3<&-

selected_dir="${row%%$'\t'*}"
if [[ -z "$selected_dir" ]]; then
  exit 0
fi

zoxide add "$selected_dir" >/dev/null 2>&1 || true

anchor_args=()
[[ -n "$orig_bid" ]] && anchor_args=(-b "$orig_bid")

if [[ "$key" == "ctrl-t" ]]; then
  err_out=$(rex window new -s "$orig_sid" --cwd "$selected_dir" --focus 2>&1)
  rc=$?
else
  direction="right"
  [[ "$key" == "ctrl-s" ]] && direction="below"
  err_out=$(rex split -s "$orig_sid" "${anchor_args[@]}" --split="$direction" --cwd "$selected_dir" --focus 2>&1)
  rc=$?
  if [[ $rc -ne 0 && -n "$orig_bid" ]]; then
    err_out=$(rex split -s "$orig_sid" --split="$direction" --cwd "$selected_dir" --focus 2>&1)
    rc=$?
  fi
fi

if [[ $rc -ne 0 ]]; then
  print -r -- "$err_out"
  printf "Press any key to close..."
  read -k 1 -s
  exit "$rc"
fi
]=]

  rex.action({
    name = "project_picker",
    title = "Open Project / Directory",
    description = "Fuzzy search zoxide directories and cached git repos and open a new split or tab",
    category = "Workflows",
    keywords = "project directory repo git zoxide gfold split open fzf",
    run = function(ctx)
      if not ctx.session_id then
        error("project_picker: no active session", 0)
      end

      local layer, err = rex.session.new_layer({
        bounds = bounds,
        focus = true,
        layout = rex.layout.block({
          flavor = "com.superlogical.terminal.shell",
          label = "project-picker",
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
              "rex-project-picker",
              ctx.session_id,
              ctx.block_id or "",
              bg_color,
              preview and "1" or "0",
            },
          },
        }),
      })

      if not layer then
        error("project_picker: failed to create floating layer: " .. tostring(err), 0)
      end

      return layer
    end,
  })

  if key and key ~= false then
    rex.bind(key, "project_picker")
  end
end

return M
