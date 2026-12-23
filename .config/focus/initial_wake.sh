#!/usr/bin/env zsh

# Works in all 3 runtimes:
#   1. Root LaunchDaemon (hyper-focus): Phase 1 as root -> drop into mike's GUI session for Phase 2
#   2. Direct `sudo`:                   Phase 1 as root -> drop to mike for Phase 2
#   3. Non-root (`./initial_wake.sh`):  escalates once via `sudo` (if interactive/cached) or skips Phase 1, then Phase 2 as mike
#
# Test full flow: sudo env -i ~/.config/focus/initial_wake.sh
# Test user half: ~/.config/focus/initial_wake.sh --user-phase

source "${0:A:h}/env.sh"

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
  local attempt
  for (( attempt = 1; attempt <= 15; attempt++ )); do
    ping -c 1 -t 2 google.com &>/dev/null && return 0
    (( attempt == 1 )) && echo "No internet access, waiting up to 30s..."
    sleep 2
  done
  # if we still don't have internet, some operations may fail, which is fine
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
    # Restart CoreAudio consumers that run as root so they don't keep stale HAL handles and spam logs.
    killall mediaremoted audioaccessoryd || true

    # Reset fseventsd if its in-memory event queue/heap has ballooned (>512 MB) and Time Machine is idle.
    fsevents_pid=$(pgrep -x fseventsd 2>/dev/null | head -n 1 || true)
    if [[ -n "$fsevents_pid" ]]; then
      fsevents_rss_kb=$(ps -o rss= -p "$fsevents_pid" 2>/dev/null | tr -d ' ' || true)
      if [[ "$fsevents_rss_kb" =~ ^[0-9]+$ ]] && (( fsevents_rss_kb > 524288 )) && tmutil status 2>/dev/null | grep -q 'Running = 0'; then
        echo "fseventsd RSS is ${fsevents_rss_kb}KB; restarting..."
        killall fseventsd || true
      fi
    fi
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
focus_activate_mise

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
  work_apps=(TablePlus "Visual Studio Code" Zui Slack Discord Buzz Weather)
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

# Snapshot running GUI process names once so quit_app can skip non-running apps
# without spawning 30+ osascript calls.
running_gui_apps=$(
  osascript \
    -e 'tell application "System Events" to set appNames to name of every application process' \
    -e 'set AppleScript'\''s text item delimiters to linefeed' \
    -e 'return appNames as text' 2>/dev/null || true
)

is_app_running_snapshot() {
  local app=$1
  pgrep -ix "$app" >/dev/null 2>&1 && return 0
  if [[ -n "$running_gui_apps" ]]; then
    print -r -- "$running_gui_apps" | grep -Fxiq -- "$app" && return 0
  fi
  return 1
}

is_app_running_live() {
  local app=$1
  pgrep -ix "$app" >/dev/null 2>&1 && return 0
  local exists
  exists=$(osascript -e "tell application \"System Events\" to exists application process \"$app\"" 2>/dev/null || true)
  [[ "$exists" == "true" ]]
}

# Poll until a process matching exact name exits (returns 0 if stopped, 1 if still running).
wait_for_process_exit() {
  local app=$1
  local max_checks=${2:-20} # 20 * 0.25s = 5s
  local i
  for (( i = 0; i < max_checks; i++ )); do
    pgrep -ix "$app" >/dev/null 2>&1 || return 0
    sleep 0.25
  done
  ! pgrep -ix "$app" >/dev/null 2>&1
}

_reopen_app() {
  local app=$1
  local attempt
  for (( attempt = 1; attempt <= 3; attempt++ )); do
    if open -g -a "$app"; then
      return 0
    fi
    (( attempt < 3 )) && sleep 1.5
  done
  echo "Failed to reopen $app"
  return 1
}

# TODO WebCatalog SSB don't like this method of quitting
quit_app() {
  local app=$1

  if ! is_app_running_snapshot "$app"; then
    return 0
  fi

  echo "Quitting $app..."

  osascript -e "with timeout of 30 seconds
  quit app \"$app\"
  end timeout"
  local osascript_rc=$?

  # Wait briefly for a graceful exit even when osascript returns 0.
  local still_running=1
  if (( osascript_rc == 0 )); then
    local i
    for (( i = 0; i < 20; i++ )); do
      if ! is_app_running_live "$app"; then
        still_running=0
        break
      fi
      sleep 0.25
    done
  fi

  if (( osascript_rc != 0 || still_running )); then
    # if the application did not quit on its own, force it
    killall "$app" 2>/dev/null || pkill -9 -ix "$app" 2>/dev/null || true
  fi
}

# Daily restart for menu-bar and long-running Electron apps.
# Pass --graceful to ask the app nicely via AppleScript and leave it alone if it does not quit.
quit_and_reopen_app() {
  local graceful=0
  if [[ "${1:-}" == "--graceful" ]]; then
    graceful=1
    shift
  fi
  local app=$1

  if (( graceful )); then
    echo "Restarting $app (graceful)..."
    if pgrep -ix "$app" >/dev/null 2>&1; then
      osascript \
        -e 'with timeout of 15 seconds' \
        -e "tell application \"$app\" to quit" \
        -e 'end timeout' >/dev/null 2>&1 || true

      # Wait up to 15s (60 * 0.25s) for a clean shutdown; never force-kill.
      if ! wait_for_process_exit "$app" 60; then
        echo "$app did not quit gracefully; leaving it running"
        return 0
      fi

      # Give macOS LaunchServices a moment to finish deregistering the dead app
      # before reopening (opening too early fails with error -600).
      sleep 1.5
    fi

    _reopen_app "$app" || true
    return 0
  fi

  echo "Restarting $app..."

  if pgrep -ix "$app" >/dev/null 2>&1; then
    # Ask the app to quit gracefully (SIGTERM).
    # -i: case-insensitive (e.g. Superwhisper runs as lowercase "superwhisper")
    # -x: match the exact process name only
    pkill -ix "$app" || true

    # Poll up to 5s (20 * 0.25s) for clean shutdown.
    if ! wait_for_process_exit "$app" 20; then
      echo "$app did not exit on SIGTERM; sending SIGKILL..."
      # -9 sends SIGKILL to force-quit an app that ignored SIGTERM.
      pkill -9 -ix "$app" || true
      wait_for_process_exit "$app" 12 || true
    fi

    # Wait after confirmed exit for macOS LaunchServices to deregister the dead
    # app from its running list (opening too early fails with error -600).
    sleep 1.5
  fi

  # Reopen the app by name (-a) in the background (-g = don't steal focus).
  _reopen_app "$app" || true
  return 0
}

for app in $apps; do
  quit_app $app
done

# Reset background camera preview daemon after quitting apps (and before reopening menu-bar apps).
killall avconferenced || true

# ControlCenter owns native macOS volume hotkeys and can keep a stale CoreAudio default-output
# handle after Phase 1's `killall coreaudiod` (showing a disabled volume banner); launchd respawns it.
killall ControlCenter || true

# Restart Spotlight knowledge updater if its DAS scheduler is wedged in a fault loop.
sk_faults=$(/usr/bin/log show --last 2m \
  --predicate 'process == "spotlightknowledged.updater" AND messageType == 17 AND eventMessage CONTAINS "Task is running"' \
  --style compact 2>/dev/null | grep -Ec '^[0-9]{4}-' || true)
if [[ "$sk_faults" =~ ^[0-9]+$ ]] && (( sk_faults > 20 )); then
  echo "spotlightknowledged.updater wedged (${sk_faults} DAS faults in 2m); restarting..."
  killall spotlightknowledged spotlightknowledged.updater || true
fi

# it seems to get junked up after a while and slow down
# a daily restart keeps it operating quickly
quit_and_reopen_app "Raycast"

# superwhisper also seems to consume a ton of resources over time
quit_and_reopen_app "Superwhisper"

quit_and_reopen_app "iMCP"

# BetterDisplay holds a CoreAudio handle and manages HID brightness key remapping; restart
# gracefully after Phase 1's `killall coreaudiod` so it reconnects cleanly and tears down HID cleanly.
quit_and_reopen_app --graceful "BetterDisplay"

# Electron apps that leak renderer memory over multi-day uptimes
quit_and_reopen_app "Todoist"
quit_and_reopen_app --graceful "Beeper Desktop"
quit_and_reopen_app "Gemini"

# there can be some lingering chrome mcp processes hanging around

# cleanup browser tabs
echo "Cleaning workspace..."
clean-workspace
