#!/bin/bash

# Manual Configuration Required:
#
#   - Google Chrome. Sync to user profile.
#   - 1Password
#   - SSH and GPG
#   - Enable location services, useful for night shift
#   - Add '~/Projects' to Spotlight exclusion to avoid matching against node_modules
#   - Slack setup. Login under various emails.
#   - Discord
#   - Some zoom configuration doesn't copy over:
#       * General > use dual monitors
#       * General > Show meeting duration
#       * Video > Hide Self View
#       * Video > Always show participant name on the video
#       * Audio > Mute my mic when joining a meeting
#       * Show meeting duration
#       TODO explode out videos from the primary area
#   - Copy raycast keychain items over to the new machine
#   - Enter GPG passphase. This should be prompted automatically when making a commit
#   - Todoist hotkey.
#   - ActivityWatch
#       * If the host names do not match between machines, you'll need to manually edit the SQL
#       * Manually import category mapping
#   - Network Preferences
#      * Safari > preferences > privacy > hide ip address: disable
#      * Sys Preferences > network > limit ip address tracking: disable

# mysql + postgres should be managed in containers

cp ~/Library/Application\ Support/Code/User/{settings,keybindings}.json .vscode/
cp ~/.config/karabiner/karabiner.json .config/karabiner/
