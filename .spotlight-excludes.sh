#!/usr/bin/env zsh
# Description: exclude noisy AI-tool, IDE, and package-cache folders from macOS Spotlight
# Usage: .spotlight-excludes.sh [--dry-run | --undo | --list]
#
# Notes:
# - Modern macOS already skips hidden dot-directories (~/.claude, ~/.codex, ~/.gemini, etc.),
#   ~/Library/Caches, ~/Library/Developer, and ~/Library/Group Containers by default.
# - ~/Library/Application Support IS indexed by default (for legacy/native app user data),
#   which causes Electron/AI apps (Code, Cursor, Claude, Codex, Discord, etc.) to churn mds.
# - Requires sudo and Full Disk Access for your terminal app to edit VolumeConfiguration.plist.

set -u

if [[ $EUID -eq 0 ]]; then
  echo "This script should not be run as root (it will prompt for sudo when needed)" >&2
  exit 1
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script is for macOS only" >&2
  exit 1
fi

mode="apply"
for arg in "$@"; do
  case $arg in
    --dry-run|-n)
      mode="dry-run"
      ;;
    --undo|--remove)
      mode="undo"
      ;;
    --list|-l)
      mode="list"
      ;;
    -h|--help)
      echo "Usage: ${0:t} [--dry-run | --undo | --list]"
      echo "  --dry-run, -n  Print paths that would be excluded without modifying Spotlight"
      echo "  --undo         Remove the exclusions managed by this script"
      echo "  --list, -l     Print current Spotlight exclusions from VolumeConfiguration.plist"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: ${0:t} [--dry-run | --undo | --list]" >&2
      exit 1
      ;;
  esac
done

SPOTLIGHT_PLIST="/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist"
PB="/usr/libexec/PlistBuddy"

# Static paths to exclude from Spotlight's Search Privacy list (:Exclusions).
# Keep this list static/top-level (do not add hundreds of dynamic node_modules paths).
static_exclusions=(
  # Code repositories (searched via rg/fd/IDE rather than Spotlight; avoids node_modules/.venv/target)
  "$HOME/Projects"

  # Electron/AI/IDE app data, logs, and local history (modern macOS Contacts/Mail/Notes use CoreSpotlight)
  "$HOME/Library/Application Support"
)

spotlight_readable() {
  if sudo "$PB" -c "Print" "$SPOTLIGHT_PLIST" >/dev/null 2>&1; then
    return 0
  fi
  echo "Error: could not read $SPOTLIGHT_PLIST" >&2
  echo "Grant Full Disk Access to your terminal app in:" >&2
  echo "  System Settings > Privacy & Security > Full Disk Access" >&2
  return 1
}

spotlight_list() {
  sudo "$PB" -c "Print :Exclusions" "$SPOTLIGHT_PLIST" 2>/dev/null \
    | sed -e '1d' -e '$d' -e 's/^ *//'
}

# Match whether existing System Settings entries include /System/Volumes/Data prefix.
spotlight_form() {
  local target="$1"
  if spotlight_list | grep -q '^/System/Volumes/Data/'; then
    printf '/System/Volumes/Data%s' "$target"
  else
    printf '%s' "$target"
  fi
}

spotlight_has() {
  local target="$1"
  local current
  current="$(spotlight_list)"
  printf '%s\n' "$current" | grep -Fxq -- "$target" \
    || printf '%s\n' "$current" | grep -Fxq -- "/System/Volumes/Data$target"
}

spotlight_backup() {
  local backup="${SPOTLIGHT_PLIST}.backup-$(date +%Y%m%d-%H%M%S)"
  if sudo cp "$SPOTLIGHT_PLIST" "$backup" 2>/dev/null; then
    echo "Backed up Spotlight config to $backup"
  fi
}

restart_spotlight() {
  echo "Restarting Spotlight (mds)..."
  sudo launchctl kickstart -k system/com.apple.metadata.mds >/dev/null 2>&1 \
    || sudo killall mds >/dev/null 2>&1 \
    || echo "Warning: could not restart Spotlight; changes will take effect after reboot" >&2
}

if [[ "$mode" == "dry-run" ]]; then
  echo "Dry run: listing paths that would be excluded from Spotlight (no changes)\n"
  for candidate in $static_exclusions; do
    if [[ -e "$candidate" ]]; then
      echo "Would exclude '$candidate'"
    else
      echo "Would exclude '$candidate' (not present yet)"
    fi
  done
  echo "\nDry run complete (${#static_exclusions} path(s))"
  exit 0
fi

sudo -v || exit 1
spotlight_readable || exit 1

if [[ "$mode" == "list" ]]; then
  spotlight_list
  exit 0
fi

if [[ "$mode" == "undo" ]]; then
  typeset -a indices
  indices=()
  i=0
  while IFS= read -r entry; do
    matched=0
    for candidate in $static_exclusions; do
      if [[ "$entry" == "$candidate" || "$entry" == "/System/Volumes/Data$candidate" ]]; then
        matched=1
        break
      fi
    done
    # Prepend so we delete from highest index down without shifting remaining indices
    (( matched )) && indices=($i $indices)
    (( i++ ))
  done < <(spotlight_list)

  if (( ${#indices} == 0 )); then
    echo "Nothing to remove from Spotlight exclusions"
    exit 0
  fi

  spotlight_backup
  for i in $indices; do
    sudo "$PB" -c "Delete :Exclusions:$i" "$SPOTLIGHT_PLIST" >/dev/null 2>&1
  done
  echo "Removed ${#indices} exclusion(s) from Spotlight"
  restart_spotlight
  exit 0
fi

# Apply exclusions
if ! sudo "$PB" -c "Print :Exclusions" "$SPOTLIGHT_PLIST" >/dev/null 2>&1; then
  if ! sudo "$PB" -c "Add :Exclusions array" "$SPOTLIGHT_PLIST" >/dev/null 2>&1; then
    echo "Error: could not create :Exclusions array in $SPOTLIGHT_PLIST" >&2
    exit 1
  fi
fi

changed=0
for candidate in $static_exclusions; do
  if spotlight_has "$candidate"; then
    echo "Skipping '$candidate' (already excluded)"
    continue
  fi
  (( changed == 0 )) && spotlight_backup
  entry="$(spotlight_form "$candidate")"
  if sudo "$PB" -c "Add :Exclusions: string $entry" "$SPOTLIGHT_PLIST" >/dev/null 2>&1; then
    echo "Excluded '$candidate' from Spotlight"
    changed=1
  else
    echo "Failed to exclude '$candidate'" >&2
  fi
done

if (( changed )); then
  restart_spotlight
fi

echo "Spotlight excludes are done"
