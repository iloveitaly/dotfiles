#!/usr/bin/env zsh
# Auto-update opted-in Git repositories when their working tree is completely clean.
# Runs via non-interactive, non-login zsh so ~/.zshenv loads PATH/mise without
# macOS /etc/zprofile's path_helper reordering /usr/bin ahead of Homebrew.

emulate -L zsh
setopt no_unset pipe_fail extended_glob

zmodload zsh/datetime

STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/git-auto-update"
STATUS_DIR="$STATE_ROOT/status"
LOCK_DIR="$STATE_ROOT/locks"

export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

usage() {
  cat <<'EOF'
Usage: git-auto-update <command> [args]

Commands:
  enable [path]    Opt a repository in (sets auto-update.enabled and registers it)
  disable [path]   Opt a repository out and unregister it
  run [path]       Update one repository (or all registered opted-in repositories)
  status           Show timer state and last run result for registered repositories
EOF
}

repo_key() {
  local repo="$1"
  if (( $+commands[shasum] )); then
    printf '%s' "$repo" | shasum -a 256 | awk '{print $1}'
  elif (( $+commands[sha256sum] )); then
    printf '%s' "$repo" | sha256sum | awk '{print $1}'
  else
    printf '%s' "${repo//\//_}"
  fi
}

now_iso() {
  strftime '%Y-%m-%dT%H:%M:%S%z' "$EPOCHSECONDS"
}

write_status() {
  local repo="$1"
  local result="$2"
  local detail="${3:-}"
  mkdir -p "$STATUS_DIR"
  local key
  key=$(repo_key "$repo")
  local ts
  ts=$(now_iso)
  local tmp="$STATUS_DIR/${key}.state.$$"
  printf '%s\t%s\t%s\t%s\n' "$ts" "$repo" "$result" "$detail" >| "$tmp"
  mv -f "$tmp" "$STATUS_DIR/${key}.state"
  print -r -- "[$ts] $repo: $result${detail:+ ($detail)}"
}

acquire_lock() {
  local lock_path="$1"
  mkdir -p "$LOCK_DIR"
  if mkdir "$lock_path" 2>/dev/null; then
    printf '%d\n' "$$" >| "$lock_path/pid"
    return 0
  fi

  # Reclaim stale lock if owning process is gone.
  if [[ -f "$lock_path/pid" ]]; then
    local old_pid
    old_pid=$(<"$lock_path/pid")
    if [[ "$old_pid" == <-> ]] && ! kill -0 "$old_pid" 2>/dev/null; then
      rm -rf "$lock_path"
      if mkdir "$lock_path" 2>/dev/null; then
        printf '%d\n' "$$" >| "$lock_path/pid"
        return 0
      fi
    fi
  fi
  return 1
}

release_lock() {
  local lock_path="$1"
  [[ -n "$lock_path" && -d "$lock_path" ]] && rm -rf "$lock_path"
}

resolve_repo() {
  local target="${1:-$PWD}"
  git -C "$target" rev-parse --path-format=absolute --show-toplevel 2>/dev/null
}

is_git_busy() {
  local git_dir="$1"
  local marker
  for marker in \
    index.lock HEAD.lock packed-refs.lock shallow.lock \
    rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
    if [[ -e "$git_dir/$marker" ]]; then
      return 0
    fi
  done
  return 1
}

is_tree_clean() {
  local repo="$1"
  local git_dir="$2"
  is_git_busy "$git_dir" && return 1
  local porcelain
  porcelain=$(git -C "$repo" status --porcelain=v1 --untracked-files=normal --ignore-submodules=none 2>/dev/null) || return 1
  [[ -z "$porcelain" ]]
}

fast_forward_trunk() {
  local repo="$1"
  local current_branch="$2"
  local origin_head default_branch

  origin_head=$(git -C "$repo" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) || return 0
  default_branch="${origin_head#origin/}"
  [[ -n "$default_branch" && "$default_branch" != "$current_branch" ]] || return 0
  git -C "$repo" show-ref --verify --quiet "refs/heads/$default_branch" || return 0

  # Git refuses non-FF updates and refuses updating a branch checked out in any worktree.
  git -C "$repo" fetch --quiet --no-write-fetch-head origin "${default_branch}:${default_branch}" 2>/dev/null || true
}

update_repo() {
  local repo="$1"

  if [[ ! -d "$repo" ]] || ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    write_status "$repo" "skipped:missing"
    return 0
  fi

  local key lock_path
  key=$(repo_key "$repo")
  lock_path="$LOCK_DIR/${key}.lock"
  if ! acquire_lock "$lock_path"; then
    write_status "$repo" "skipped:locked"
    return 0
  fi

  {
    local git_dir
    git_dir=$(git -C "$repo" rev-parse --path-format=absolute --git-dir 2>/dev/null) || {
      write_status "$repo" "error:git-dir"
      return 0
    }

    if is_git_busy "$git_dir"; then
      write_status "$repo" "skipped:busy"
      return 0
    fi

    if ! git -C "$repo" fetch --quiet --prune --no-write-fetch-head 2>/dev/null; then
      write_status "$repo" "fetch-failed"
      return 0
    fi

    local branch
    if ! branch=$(git -C "$repo" symbolic-ref --quiet --short HEAD 2>/dev/null); then
      write_status "$repo" "fetched:detached"
      return 0
    fi

    fast_forward_trunk "$repo" "$branch"

    local upstream
    if ! upstream=$(git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null); then
      write_status "$repo" "fetched:no-upstream" "$branch"
      return 0
    fi

    local counts behind ahead
    counts=$(git -C "$repo" rev-list --left-right --count "${upstream}...HEAD" 2>/dev/null) || {
      write_status "$repo" "error:rev-list" "$branch"
      return 0
    }
    read -r behind ahead <<< "$counts"

    if (( behind == 0 )); then
      if (( ahead > 0 )); then
        write_status "$repo" "up-to-date" "$branch, ahead:$ahead"
      else
        write_status "$repo" "up-to-date" "$branch"
      fi
      return 0
    fi

    if ! is_tree_clean "$repo" "$git_dir"; then
      write_status "$repo" "skipped:dirty" "$branch, behind:$behind, ahead:$ahead"
      return 0
    fi

    if (( ahead == 0 )); then
      if git -C "$repo" merge --ff-only --quiet "$upstream" 2>/dev/null; then
        write_status "$repo" "fast-forwarded" "$branch, +$behind"
      else
        write_status "$repo" "ff-failed" "$branch, behind:$behind"
      fi
      return 0
    fi

    # Diverged (behind > 0 && ahead > 0): never flatten local merge commits silently.
    local merge_count
    merge_count=$(git -C "$repo" rev-list --merges --count "${upstream}..HEAD" 2>/dev/null || echo 1)
    if (( merge_count > 0 )); then
      write_status "$repo" "skipped:has-merges" "$branch, behind:$behind, ahead:$ahead"
      return 0
    fi

    # In-memory conflict check via git replay: zero working-tree/index mutation on conflict.
    if ! git -C "$repo" replay --ref-action=print --onto "$upstream" "${upstream}..HEAD" >/dev/null 2>&1; then
      write_status "$repo" "skipped:conflict" "$branch, behind:$behind, ahead:$ahead"
      return 0
    fi

    # Re-check cleanliness immediately before mutating the working tree.
    if ! is_tree_clean "$repo" "$git_dir"; then
      write_status "$repo" "skipped:dirty" "$branch, behind:$behind, ahead:$ahead"
      return 0
    fi

    if git -C "$repo" -c rebase.autoStash=false rebase --quiet "$upstream" 2>/dev/null; then
      write_status "$repo" "rebased" "$branch, onto $upstream (+$behind, replayed:$ahead)"
    else
      git -C "$repo" rebase --abort >/dev/null 2>&1 || true
      write_status "$repo" "rebase-failed" "$branch, behind:$behind, ahead:$ahead"
    fi
  } always {
    release_lock "$lock_path"
  }
}

check_repo_readiness() {
  local repo="$1"
  local git_prefix="git"
  local pwd_repo
  pwd_repo=$(resolve_repo "$PWD" 2>/dev/null || true)
  [[ "$pwd_repo" == "$repo" ]] || git_prefix="git -C ${(q)repo}"

  local remotes
  remotes=$(git -C "$repo" remote 2>/dev/null || true)
  if [[ -z "$remotes" ]]; then
    print -u2 -- "Warning: no Git remote configured; auto-update will fail to fetch until a remote is added."
    return 0
  fi

  local branch
  if ! branch=$(git -C "$repo" symbolic-ref --quiet --short HEAD 2>/dev/null); then
    print -u2 -- "Warning: HEAD is detached; auto-update will only fetch until you check out a branch with an upstream."
    return 0
  fi

  if ! git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
    print -u2 -- "Warning: branch '$branch' has no upstream tracking branch; auto-update will only fetch and will not fast-forward or rebase it."
    if git -C "$repo" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
      print -u2 -- "  Fix with: $git_prefix branch -u origin/$branch"
    else
      local origin_head
      if origin_head=$(git -C "$repo" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null); then
        print -u2 -- "  Fix with: $git_prefix push -u origin $branch  (or: $git_prefix branch -u $origin_head)"
      else
        print -u2 -- "  Fix with: $git_prefix branch -u <remote>/<branch>"
      fi
    fi
  fi

  if [[ "$OSTYPE" == darwin* ]]; then
    if ! launchctl print "gui/$(id -u)/dev.mise.git-auto-update" >/dev/null 2>&1; then
      print -u2 -- "Warning: launchd timer is not loaded; run 'mise -C ~ bootstrap macos launchd-agents apply'."
    fi
  elif (( $+commands[systemctl] )); then
    if ! systemctl --user is-active --quiet dev.mise.git-auto-update-timer.timer 2>/dev/null; then
      print -u2 -- "Warning: systemd timer is not active; run 'mise -C ~ bootstrap linux systemd-units apply'."
    fi
  fi
}

cmd_enable() {
  local repo
  repo=$(resolve_repo "${1:-$PWD}") || {
    print -u2 -- "Error: '${1:-$PWD}' is not inside a Git repository."
    return 1
  }

  git -C "$repo" config auto-update.enabled true

  local -a existing
  existing=("${(@f)$(git config --global --get-all auto-update.repo 2>/dev/null || true)}")
  if (( ${existing[(Ie)$repo]} == 0 )); then
    git config --global --add auto-update.repo "$repo"
  fi

  print -r -- "Enabled git auto-update for $repo"
  check_repo_readiness "$repo"
}

cmd_disable() {
  local target="${1:-$PWD}"
  local repo
  if repo=$(resolve_repo "$target"); then
    git -C "$repo" config auto-update.enabled false
  else
    repo="${target:A}"
  fi

  git config --global --fixed-value --unset-all auto-update.repo "$repo" 2>/dev/null || true
  print -r -- "Disabled git auto-update for $repo"
}

cmd_run() {
  if (( $# > 0 )); then
    local repo
    repo=$(resolve_repo "$1") || {
      print -u2 -- "Error: '$1' is not inside a Git repository."
      return 1
    }
    update_repo "$repo"
    return 0
  fi

  local -a repos
  repos=("${(@f)$(git config --global --get-all auto-update.repo 2>/dev/null || true)}")
  repos=(${(u)repos:#})

  if (( ${#repos} == 0 )); then
    return 0
  fi

  local repo enabled
  for repo in "${repos[@]}"; do
    if [[ ! -d "$repo" ]]; then
      write_status "$repo" "skipped:missing"
      continue
    fi
    enabled=$(git -C "$repo" config --bool --get auto-update.enabled 2>/dev/null || echo false)
    if [[ "$enabled" != "true" ]]; then
      write_status "$repo" "skipped:disabled"
      continue
    fi
    update_repo "$repo"
  done
}

cmd_status() {
  if [[ "$OSTYPE" == darwin* ]]; then
    if launchctl print "gui/$(id -u)/dev.mise.git-auto-update" >/dev/null 2>&1; then
      print -r -- "Timer: launchd (dev.mise.git-auto-update) active"
    else
      print -r -- "Timer: launchd (dev.mise.git-auto-update) not loaded — run 'mise -C ~ bootstrap macos launchd-agents apply'"
    fi
  elif (( $+commands[systemctl] )); then
    local state
    state=$(systemctl --user is-active dev.mise.git-auto-update-timer.timer 2>/dev/null || echo inactive)
    print -r -- "Timer: systemd --user (dev.mise.git-auto-update-timer.timer) $state"
  fi

  local -a repos
  repos=("${(@f)$(git config --global --get-all auto-update.repo 2>/dev/null || true)}")
  repos=(${(u)repos:#})

  if (( ${#repos} == 0 )); then
    print -r -- "No repositories registered. Run 'git-auto-update enable' inside a repo."
    return 0
  fi

  print -r -- ""
  local repo key state_file enabled ts s_repo result detail
  for repo in "${repos[@]}"; do
    enabled="missing"
    [[ -d "$repo" ]] && enabled=$(git -C "$repo" config --bool --get auto-update.enabled 2>/dev/null || echo false)
    key=$(repo_key "$repo")
    state_file="$STATUS_DIR/${key}.state"
    if [[ -f "$state_file" ]]; then
      IFS=$'\t' read -r ts s_repo result detail < "$state_file"
      print -r -- "$repo  [enabled:$enabled]  $result${detail:+ ($detail)}  @ $ts"
    else
      print -r -- "$repo  [enabled:$enabled]  (never run)"
    fi
  done
}

case "${1:-}" in
  enable)
    shift
    cmd_enable "$@"
    ;;
  disable)
    shift
    cmd_disable "$@"
    ;;
  run)
    shift
    cmd_run "$@"
    ;;
  status)
    shift
    cmd_status "$@"
    ;;
  -h|--help|"")
    usage
    [[ -n "${1:-}" ]]
    ;;
  *)
    print -u2 -- "Unknown command: $1"
    usage >&2
    exit 1
    ;;
esac
