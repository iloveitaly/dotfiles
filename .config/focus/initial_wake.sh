#!/usr/bin/env zsh

# test with `sudo env -i .config/focus/initial_wake.sh`

# assume the script is executed without common environment variables
# additionally, since it's not executed in login mode, ~/.zshrc is not loaded
export USER=mike
export HOME=/Users/$USER
# Prevent root-owned __pycache__ dirs inside ~/.local/share/uv/tools when invoked as root by hyper-focus
export PYTHONDONTWRITEBYTECODE=1
# add `mise` bin to path
export PATH="$HOME/.local/bin:/sbin:/usr/sbin:/opt/homebrew/bin:$PATH"

# for macos-logout, and other functions
source ~/.functions

# for api keys
source ~/.extra

# focus-specific secrets (gitignored; e.g. TODOIST_API_KEY for clean-workspace)
if [[ -f ~/.config/focus/secrets.sh ]]; then
  source ~/.config/focus/secrets.sh
fi

source ~/.config/focus/functions.sh

unthrottle-internet

# do we have internet access?
if ! ping -c 1 google.com &>/dev/null; then
  echo "No internet access, waiting for 1 minute"
  sleep 120
fi

# if we don't have internet after this, some of the operations will will fail, which is completely fine

work_apps=()

# close work related apps on sunday
if [ $(date +%u) -eq 7 ]; then
  # TODO maybe turn on DND too? via raycast status?

  # wait for 5 minutes to download some stuff, give the user time to clean up, etc
  osascript -e 'display notification "Sunday Cleanup! 30m Until Shutdown" with title "Focus"'

  # the most we can wait is 10m
  # https://github.com/iloveitaly/hyper-focus/blob/0d23d022a3bd2fe914c38ff859275d845dd71d52/Sources/hyper-focus/taskrunner.swift#L13
  sleep 500

  # TODO we can use the DND raycast script here

  echo "It's sunday, closing additional apps..."
  work_apps=(TablePlus "Visual Studio Code" Zui)

  # can we cause pause arq as well?

  echo "Now, throttle the internet, since it's sunday"
  throttle-internet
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

# Reset audio/video daemons after quitting apps (and before reopening Superwhisper/menu-bar apps)
# so accumulated CoreAudio client listeners and background camera preview sessions clear cleanly.
if (( EUID == 0 )); then
  killall coreaudiod || true
else
  sudo -n killall coreaudiod || true
fi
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

# in case you overrode them for some testing
clear-dns-servers
