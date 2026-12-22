# macOS maintenance recipes (imported by root Justfile)

# Bootstrap Amber plugin manager and install Rex plugins
[macos]
[group('macos')]
install-rex:
    [[ -d ~/.local/share/rex/amber ]] || curl -fsSL https://raw.githubusercontent.com/rawnly/amber/main/install.sh | sh >/dev/null
    rex config reload
    ~/.local/share/rex/amber/bin/amber install --plain

# List installed Quick Look plugins
[macos]
[group('macos')]
list-quicklook:
    qlmanage -m plugins

# Install LaunchAgent that toggles Wi-Fi off when wired Ethernet is connected.
# Kept manual because mise's [bootstrap.macos.launchd.agents] does not support WatchPaths.
[macos]
[group('macos')]
install-wifi-auto-toggle:
    cp ./wifi-auto-toggle.plist ~/Library/LaunchAgents/mikebianco.wifi-auto-toggle.plist
    rm -f /tmp/wifi-auto-toggle.state
    launchctl bootout gui/$(id -u)/mikebianco.wifi-auto-toggle 2>/dev/null || true
    launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/mikebianco.wifi-auto-toggle.plist

# Install all macOS LaunchAgents and LaunchDaemons
[macos]
[group('macos')]
configure-launchagents:
    just install-wifi-auto-toggle
    mise -C ~ bootstrap macos launchd-agents apply --yes
    mise -C ~ bootstrap macos launchd-daemons apply --yes

# Apply default macOS file/URL handlers via utiluti
[macos]
[group('macos')]
configure-defaults:
    utiluti manage \
      --type-file "$HOME/.config/utiluti/types.plist" \
      --url-file "$HOME/.config/utiluti/urls.plist"

# Pull live VS Code and Cursor settings/keybindings back into .vscode/
[macos]
[group('macos')]
pull-ide-integration:
    cp ~/Library/Application\ Support/Code/User/{settings,keybindings}.json .vscode/
    cp ~/.cursor/{settings.json,keybindings.json} .vscode/

# Export OrbStack Development Root CA so Python requests (and other tools)
# can verify *.orb.local HTTPS certificates.
#
# Why this is needed:
# - OrbStack only installs its root CA into the macOS user keychain.
# - Python's requests + certifi does not read the system/user keychain.
# - Without this, you get SSL certificate verification errors on *.orb.local.
#
# REQUESTS_CA_BUNDLE *replaces* certifi's defaults rather than adding to
# them, so pointing it at just the OrbStack cert would break every other
# HTTPS call. We export the OrbStack root and concatenate it with
# certifi's bundle to produce a single merged PEM.
#
# Re-run after upgrading certifi or if OrbStack rotates its root.
#
# Then in your shell rc or direnv:
#   export REQUESTS_CA_BUNDLE="$HOME/.orbstack/certs/bundle.pem"
#   export SSL_CERT_FILE="$HOME/.orbstack/certs/bundle.pem"
#
# https://github.com/orbstack/orbstack/issues/1159
[macos]
[group('macos')]
[doc("Export OrbStack Development Root CA for Python requests/certifi")]
export-orbstack-ca:
    mkdir -p ~/.orbstack/certs
    security find-certificate -a -c "OrbStack Development Root CA" -p > ~/.orbstack/certs/ca.pem.tmp
    test -s ~/.orbstack/certs/ca.pem.tmp
    mv ~/.orbstack/certs/ca.pem.tmp ~/.orbstack/certs/ca.pem
    cat "$(python -m certifi)" ~/.orbstack/certs/ca.pem > ~/.orbstack/certs/bundle.pem.tmp
    mv ~/.orbstack/certs/bundle.pem.tmp ~/.orbstack/certs/bundle.pem

# Configure macOS Docker/OrbStack defaults, LAN/bridge isolation, and remote contexts
[macos]
[group('macos')]
[script]
set-docker-config:
    cfg="$HOME/.orbstack/config/docker.json"
    mkdir -p "${cfg:h}"
    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' EXIT
    { cat "$cfg" 2>/dev/null || echo '{}'; } | jq 'del(.["max-concurrent-uploads"]) | . * {
      "containerd-snapshotter": true,
      "max-concurrent-downloads": 8,
      "log-driver": "json-file",
      "log-opts": { "max-size": "10m", "max-file": "3" },
      "builder": { "gc": { "enabled": true, "defaultKeepStorage": "20GB" } },
      "default-address-pools": [{ "base": "172.28.0.0/14", "size": 24 }]
    }' > "$tmp"
    mv "$tmp" "$cfg"

    # Stop Apple's container runtime so it doesn't run alongside OrbStack.
    if command -v container >/dev/null; then
        container system stop 2>/dev/null || true
    fi

    if command -v orb >/dev/null; then
        # Keep container and Linux VM ports bound to loopback instead of LAN interfaces.
        orb config set docker.expose_ports_to_lan false
        orb config set machines.expose_ports_to_lan false
        # Disable bridge100+/vmenet* virtual NICs (reduces Tailscale advertised endpoints; use localhost:<port> instead of *.orb.local).
        orb config set network_bridge false
        # Run x86_64 binaries/containers on Apple Silicon via Rosetta.
        orb config set rosetta true
        # Exclude OrbStack VM/container data from Time Machine backups.
        orb config set data_allow_backup false
        orb stop && orb start
    fi

    for host in ${=DOCKER_HOSTS:-}; do
        docker context create "$host" --docker "host=ssh://$host@$host.lan" 2>/dev/null || true
    done

# Exclude noisy AI-tool, IDE, and code folders from macOS Spotlight
[macos]
[group('macos')]
[script("zsh", "-u")]
[arg("dry_run", long="dry-run", short="n", value="1", help="Print paths without modifying Spotlight")]
[arg("undo", long="undo", value="1", help="Remove the exclusions managed by this recipe")]
[arg("list", long="list", short="l", value="1", help="Print current Spotlight exclusions")]
spotlight-excludes dry_run="0" undo="0" list="0":
    # Notes:
    # - Modern macOS already skips hidden dot-directories (~/.claude, ~/.codex, ~/.gemini, etc.),
    #   ~/Library/Caches, ~/Library/Developer, and ~/Library/Group Containers by default.
    # - ~/Library/Application Support IS indexed by default (for legacy/native app user data),
    #   which causes Electron/AI apps (Code, Cursor, Claude, Codex, Discord, etc.) to churn mds.
    # - Requires sudo and Full Disk Access for your terminal app to edit VolumeConfiguration.plist.

    if [[ $EUID -eq 0 ]]; then
      echo "This recipe should not be run as root (it will prompt for sudo when needed)" >&2
      exit 1
    fi

    dry_run={{ dry_run }}
    undo={{ undo }}
    list={{ list }}

    if (( dry_run + undo + list > 1 )); then
      echo "Error: pass at most one of --dry-run, --undo, or --list" >&2
      exit 1
    fi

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

    if (( dry_run )); then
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

    if (( list )); then
      spotlight_list
      exit 0
    fi

    if (( undo )); then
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

# Exclude node_modules, caches, and noisy AI/dev directories from Time Machine
[macos]
[group('macos')]
[script("zsh", "-u")]
[arg("dry_run", long="dry-run", short="n", value="1", help="Print paths that would be excluded without calling tmutil")]
time-machine-excludes dry_run="0":
    if [[ $EUID -eq 0 ]]; then
      echo "This recipe should not be run as root" 1>&2
      exit 1
    fi

    dry_run={{ dry_run }}

    if (( dry_run )); then
      echo "Dry run: listing paths that would be excluded (no tmutil changes)\n"
    fi

    # clear out any existing exclusions:
    # sudo defaults write /Library/Preferences/com.apple.TimeMachine.plist SkipPaths -array

    static_exclusions=(
      # XDG / general tool caches (pip, huggingface, etc.)
      "$HOME/.cache"
      "$HOME/.orbstack"
      "$HOME/.docker"
      "$HOME/.mise"
      "$HOME/.cursor"
      "$HOME/.claude"
      "$HOME/.codex"
      "$HOME/.gemini"
      "$HOME/.grok"
      "$HOME/.opencode"
      "$HOME/.dropbox"
      # OrbStack NFS mount: tmutil rejects it (EINVAL). Real data is under
      # .orbstack + Group Containers (globbed below).
      # "$HOME/OrbStack"
      "$HOME/.local/share/mise"
      # Go module / build cache (GOPATH)
      "$HOME/.local/share/go"
      # uv Python package / tool cache
      "$HOME/.local/share/uv"
      "$HOME/.local/share/yarn"
      # zinit zsh plugin manager clones
      "$HOME/.local/share/zinit"
      # Cursor agent runtime + bundled node_modules
      "$HOME/.local/share/cursor-agent"
      "$HOME/.local/share/claude"
      "$HOME/.local/share/opencode"
      "$HOME/.local/share/rex"
      "$HOME/.Trash"
      "$HOME/.npm"
      "$HOME/.pnpm"
      "$HOME/.pnpm-state"
      "$HOME/.vscode/extensions"
      "$HOME/.rustup"
      "$HOME/.cargo"
      "$HOME/.yarn"

      # Siri/suggestion context streams (regenerated; not user documents)
      "$HOME/Library/Biome"
      # Elixir Mix build cache
      "$HOME/Library/Caches/mix"
      # Homebrew bottle / download cache
      "$HOME/Library/Caches/Homebrew"
      # Playwright browser binaries
      "$HOME/Library/Caches/ms-playwright"
      # pip wheel / http cache
      "$HOME/Library/Caches/pip"
      # CocoaPods specs / download cache
      "$HOME/Library/Caches/CocoaPods"
      # Xcode DerivedData, simulators, device support
      "$HOME/Library/Developer"
      # Shared Application Support cache bucket
      "$HOME/Library/Application Support/Caches"
      # Apple Container (containers CLI / VM images and runtime data)
      "$HOME/Library/Application Support/com.apple.container"
      "$HOME/Library/Application Support/superwhisper"
      "$HOME/Library/Application Support/MacWhisper"
      "$HOME/Library/Application Support/Claude"
      "$HOME/Library/Application Support/Codex"
      "$HOME/Library/Application Support/Cursor"
      "$HOME/Library/Application Support/Antigravity"
      "$HOME/Library/Application Support/rex"
      "$HOME/Library/Application Support/com.superlogical.rex"
      "$HOME/Library/Application Support/Dash"
      "$HOME/Library/Application Support/WebCatalog"
      "$HOME/Library/Application Support/Code"
      "$HOME/Library/Application Support/Superhuman"
      # Raycast clipboard media and bundled Node runtimes/caches (core DBs remain backed up)
      "$HOME/Library/Application Support/com.raycast.macos/clipboard"
      "$HOME/Library/Application Support/com.raycast.macos/node"
      "$HOME/Library/Application Support/com.raycast.macos/NodeJS"
      "$HOME/.config/raycast/node-compile-cache"

      # Siri/suggestion context (system-level, if present)
      /Library/Biome
      # Command Line Tools / platform SDKs
      /Library/Developer
    )

    # Roots already excluded from Time Machine. Used to skip nested discoveries.
    excluded_roots=()

    # Returns 0 if $1 is equal to, or nested under, any path in excluded_roots.
    # Note: never use a local named `path` — in zsh it is tied to PATH and breaks
    # command lookup (e.g. "command not found: sudo").
    is_under_excluded() {
      local candidate="${1%/}"
      local root
      for root in $excluded_roots; do
        root="${root%/}"
        if [[ "$candidate" == "$root" || "$candidate" == "$root"/* ]]; then
          return 0
        fi
      done
      return 1
    }

    # Add a fixed-path Time Machine exclusion unless a parent is already excluded.
    exclude_path() {
      local candidate="${1%/}"

      if is_under_excluded "$candidate"; then
        echo "Skipping '$candidate' (parent already excluded)"
        return 0
      fi

      if [[ ! -d $candidate ]]; then
        echo "Invalid path: $candidate"
        return 1
      fi

      if (( dry_run )); then
        echo "Would exclude '$candidate'"
      else
        echo "Excluding '$candidate' from time machine..."
        if ! sudo tmutil addexclusion -p "$candidate"; then
          echo "Failed to exclude '$candidate' (tmutil error; not tracking as excluded)" 1>&2
          return 1
        fi
      fi
      excluded_roots+=("$candidate")
    }

    # Exclude discovered paths from stdin. Lexicographic order puts parents before
    # nested children (a path is a strict prefix of any path under it).
    # Call via process substitution (`< <(...)`), not a pipe, so excluded_roots
    # updates stay in this shell (zsh runs pipeline stages in subshells).
    exclude_discovered() {
      local -a found
      local candidate line

      found=()
      while IFS= read -r line; do
        [[ -n $line ]] || continue
        found+=("${line%/}")
      done

      (( ${#found} == 0 )) && return 0

      for candidate in ${(o)found}; do
        exclude_path "$candidate"
      done
    }

    # https://apple.stackexchange.com/questions/384455/how-to-ignore-all-the-node-modules-folders-from-time-machine

    # Replace $HOME with an empty string, since fdfind does *not* treat --exclude as an absolute path
    # https://github.com/sharkdp/fd/issues/1577
    expanded_exclusions=("${(@)static_exclusions/#$HOME\//}")

    # Prefix each exclusion pattern with --exclude= for use in fdfind
    prefixed_exclusions=("${(@)expanded_exclusions/#/--exclude=}")

    # exclude the above folders
    for exclusion in $static_exclusions; do
      exclude_path "$exclusion"
    done

    # Group Containers whose team-id prefix varies (e.g. HUAQ24HBR6.dev.orbstack).
    group_container_globs=(
      "*.dev.orbstack"                 # OrbStack Linux VM disk / container data
      "*.groups.com.apple.podcasts"    # Podcasts downloads / library
      "group.com.apple.SiriTTS"        # Siri TTS voice assets
    )
    echo "\nExcluding selected group containers from time machine..."
    for glob in $group_container_globs; do
      for group_container in "$HOME/Library/Group Containers"/${~glob}(N/); do
        exclude_path "$group_container"
        # Keep fd from walking this tree during later discovery
        prefixed_exclusions+=("--exclude=${group_container:t}")
      done
    done

    # Exclude package roots / build caches before node_modules so anything under a
    # discovered .venv or target (etc.) is already in excluded_roots and skipped.
    #
    # Path-segment anchors (e.g. /target$) avoid false positives like obj.target or
    # symlink_target that matched a bare target$ suffix.
    echo "\nExcluding package management and build cache directories from time machine..."
    exclude_discovered < <(
      fd -uuu --color never --type d --absolute-path --full-path \
        '(/\.venv|/\.pnpm|/vendor/bundle|/target|/\.elixir_ls|/_build)$' \
        $prefixed_exclusions \
        $HOME
    )

    echo "\nExcluding node_modules from time machine..."
    # Skip .venv/target during search. Drop nested node_modules under other
    # node_modules up front; exclude_discovered skips anything under an already-
    # excluded parent (including .venv / target from above).
    exclude_discovered < <(
      fd -uuu --type d --absolute-path --full-path '/node_modules$' \
        --exclude=.venv \
        --exclude=target \
        $prefixed_exclusions \
        $HOME | rg --max-columns=0 --pcre2 '^(?!.*\/node_modules\/.*\/node_modules\/).*\/node_modules\/?$' --no-filename --no-column --no-line-number --color never
    )

    if (( dry_run )); then
      echo "\nDry run complete (${#excluded_roots} path(s) would be excluded)"
    else
      echo "Time machine excludes are done"
    fi
