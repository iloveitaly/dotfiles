#!/usr/bin/env zsh

# Works in all 3 runtimes:
#   1. Root LaunchDaemon (hyper-focus): Phase 1 as root -> drop into mike's GUI session for Phase 2
#   2. Direct `sudo`:                   Phase 1 as root -> drop to mike for Phase 2
#   3. Non-root (`./initial_wake.sh`):  escalates once via `sudo` (if interactive/cached) or skips Phase 1, then Phase 2 as mike
#
# Test full flow: sudo env -i ~/.config/focus/initial_wake.sh
# Test user half: ~/.config/focus/initial_wake.sh --user-phase

# assume the script is executed without common environment variables
# additionally, since it's not executed in login mode, ~/.zshrc is not loaded
export USER=mike
export HOME=/Users/$USER
# add `mise` bin to path
export PATH="$HOME/.local/bin:/sbin:/usr/sbin:/opt/homebrew/bin:$PATH"

target_uid=$(id -u "$USER")
user_phase_only=0
[[ "${1:-}" == "--user-phase" ]] && user_phase_only=1

run_as_user() {
  if [[ $(id -u) -ne 0 ]]; then
    "$@"
  elif launchctl print "gui/$target_uid" &>/dev/null; then
    launchctl asuser "$target_uid" sudo -u "$USER" "$@"
  else
    sudo -u "$USER" "$@"
  fi
}

wait_for_network() {
  # do we have internet access?
  if ! ping -c 1 google.com &>/dev/null; then
    echo "No internet access, waiting for 2 minutes"
    sleep 120
  fi
  # if we don't have internet after this, some of the operations will fail, which is completely fine
}

# ==============================================================================
# Phase 1: Root-only operations (pfctl, dnctl, networksetup, coreaudiod)
# ==============================================================================
if (( ! user_phase_only )); then
  if [[ $(id -u) -ne 0 ]]; then
    if sudo -n true 2>/dev/null || [[ -t 0 ]]; then
      # Escalate once upfront so Sunday's `sleep 500` doesn't outlive sudo's 5m cache
      exec sudo "${0:A}"
    else
      echo "Not root and no interactive sudo; skipping root-only firewall/DNS/audio steps"
      wait_for_network
    fi
  else
    source ~/.functions
    source ~/.config/focus/functions.sh

    unthrottle-internet
    # in case you overrode them for some testing
    clear-dns-servers

    wait_for_network

    if [[ $(date +%u) -eq 7 ]]; then
      # TODO maybe turn on DND too? via raycast status?

      # wait for 5 minutes to download some stuff, give the user time to clean up, etc
      run_as_user osascript -e 'display notification "Sunday Cleanup! 30m Until Shutdown" with title "Focus"'

      # the most we can wait is 10m
      # https://github.com/iloveitaly/hyper-focus/blob/0d23d022a3bd2fe914c38ff859275d845dd71d52/Sources/hyper-focus/taskrunner.swift#L13
      sleep 500

      # TODO we can use the DND raycast script here
      # can we cause pause arq as well?

      echo "Now, throttle the internet, since it's sunday"
      throttle-internet
    fi

    # Reset CoreAudio daemon (runs as _coreaudiod, requires root) so accumulated client listeners clear cleanly.
    killall coreaudiod || true
  fi
fi

# ==============================================================================
# Privilege-drop barrier: Phase 2 is guaranteed to NEVER run as root
# ==============================================================================
if [[ $(id -u) -eq 0 ]]; then
  if launchctl print "gui/$target_uid" &>/dev/null; then
    exec launchctl asuser "$target_uid" sudo -u "$USER" "${0:A}" --user-phase
  else
    exec sudo -u "$USER" "${0:A}" --user-phase
  fi
fi

# ==============================================================================
# Phase 2: User-space work (always runs as mike, inside gui/$target_uid if active)
# ==============================================================================
if [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate zsh --shims)"
fi

source ~/.exports

# for macos-logout, and other functions
source ~/.functions

# for api keys
source ~/.extra

# focus-specific secrets (gitignored; e.g. TODOIST_API_KEY for clean-workspace)
if [[ -f ~/.config/focus/secrets.sh ]]; then
  source ~/.config/focus/secrets.sh
fi

work_apps=()

# close work related apps on sunday
if [[ $(date +%u) -eq 7 ]]; then
  echo "It's sunday, closing additional apps..."
  work_apps=(TablePlus "Visual Studio Code" Zui)
fi

apps=(
  $work_apps
  GitHub
  Dropbox Numbers Stocks SoundPaste
  Buffer Signal Telegram
  Podcasts Spotify "YT Music"
  Dictionary Notes Preview "QuickTime Player" Contacts
  zoom.us FaceTime Gmail "System Settings" Music
  "Google Software Update" "Google Chrome Canary" "Firefox"
  "Activity Monitor" "System Preferences" "App Store" "Disk Utility" "System Information" Console "Find My"
)

# TODO WebCatalog SSB don't like this method of quitting
quit_app() {
  local app=$1

  echo "Quitting $app..."

  osascript -e "with timeout of 30 seconds
  quit app \"$app\"
  end timeout"

  if [ $? -ne 0 ]; then
    # if the application did not quit on it's own, let's force it!
    killall "$app"
  fi

  # TODO check if the application is still running and try the kill approach
}

# Daily restart for menu-bar and long-running Electron apps.
quit_and_reopen_app() {
  local app=$1

  echo "Restarting $app..."

  # Ask the app to quit gracefully (SIGTERM).
  # -i: case-insensitive (e.g. Superwhisper runs as lowercase "superwhisper")
  # -x: match the exact process name only
  # || true: don't fail if the app isn't currently running
  pkill -ix "$app" || true

  # Wait for clean shutdown AND for macOS LaunchServices to finish removing the
  # dead app from its running list (opening too early fails with error -600).
  sleep 5

  # Check if the app is still running (>/dev/null hides the printed PID).
  if pgrep -ix "$app" >/dev/null; then
    echo "$app did not exit on SIGTERM; sending SIGKILL..."
    # -9 sends SIGKILL to force-quit an app that ignored SIGTERM.
    pkill -9 -ix "$app" || true
    # Wait for LaunchServices to deregister the killed process before reopening.
    sleep 2
  fi

  # Reopen the app by name (-a) in the background (-g = don't steal focus).
  open -g -a "$app" || echo "Failed to reopen $app"
  return 0
}

for app in $apps; do
  quit_app $app
done

# Reset background camera preview daemon after quitting apps (and before reopening menu-bar apps).
killall avconferenced || true

# it seems to get junked up after a while and slow down
# a daily restart keeps it operating quickly
quit_and_reopen_app "Raycast"

# superwhisper also seems to consume a ton of resources over time
quit_and_reopen_app "Superwhisper"

quit_and_reopen_app "iMCP"

# Electron apps that leak renderer memory over multi-day uptimes
quit_and_reopen_app "Todoist"
quit_and_reopen_app "Beeper Desktop"
quit_and_reopen_app "Gemini"

# there can be some lingering chrome mcp processes hanging around

# cleanup browser tabs
echo "Cleaning workspace..."
clean-workspace

echo "Cleaning cache..."
# Cap the runtime so a large cache cannot stall wake; --force avoids waiting on any unrelated uv process.
timeout 60s uv cache clean --force || echo "uv cache clean skipped"
