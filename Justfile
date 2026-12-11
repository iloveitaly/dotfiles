set shell := ["zsh", "-cu", "-o", "pipefail"]

# determines what shell to use for [script]
set script-interpreter := ["zsh", "-euBh", "-o", "pipefail"]

set unstable

upgrade:
    brew upgrade -y awscli git zsh gmailctl dolt fx imcp openusage httpie eza telnet speedtest yt-dlp vibe-island
    if brew list --cask activitywatch@experimental >/dev/null 2>&1; then brew upgrade -y --cask activitywatch@experimental; fi
    gh extension upgrade --all

    mise self-update -y
    mise upgrade -y --no-global

    if command -v uv >/dev/null; then uv tool upgrade --all; fi
    if command -v gcloud >/dev/null; then gcloud components update --quiet; fi
    if command -v gwscli >/dev/null; then curl -fsSL https://dl.google.com/workspace-cli/install.sh | bash && tmp=$(mktemp -d) && gwscli skills install --dir "$tmp" && pnpx skills add "$tmp" -g --agent claude-code cursor codex opencode github-copilot gemini-cli antigravity-cli antigravity -y && rm -rf "$tmp"; fi

    ya pkg upgrade --discard
    pnpm update -g --latest -y
    pnpx skills update -g -y
    XDG_CONFIG_HOME="{{ justfile_directory() }}/.config" nvim --headless "+Lazy! update" +qa
    if command -v amber >/dev/null; then amber self-update && amber install --plain && amber update --plain; fi

    # zinit update has job-control/pager quirks in non-interactive subshells
    echo "Please run \`zinit update\` in an interactive shell to update zinit plugins."

    just sync
    mise prune -y
    git add -A -- .config/mise/mise.lock .config/mise/locks .config/nvim/lazy-lock.json

# linux installs have a custom sync command that is run
[macos]
sync:
    rsync --exclude-from=install/standard-exclude.txt --exclude=.config/git/config -av . ~
    rsync -av --delete --exclude='_*' .config/mbianco/zsh_plugins/ ~/.config/mbianco/zsh_plugins/

    # install hub config to ~/.gitconfig, then inject macOS auth include
    cp .config/git/config ~/.gitconfig
    lineinfile add --bof "[include] path = ./.config/git/auth-macos" ~/.gitconfig

    # Share ~/.config/pnpm with non-XDG macOS processes (GUI apps, MCP servers, launchd)
    # Note: pnpm mutates ~/.config/pnpm/config.yaml on `pnpm approve-builds -g`; sync overwrites it.
    [[ -L ~/Library/Preferences/pnpm ]] || { rm -rf ~/Library/Preferences/pnpm && ln -s ~/.config/pnpm ~/Library/Preferences/pnpm; }

[macos]
watch:
    watchexec -- just sync

[macos]
_sync: sync

[macos]
install-rex:
    [[ -d ~/.local/share/rex/amber ]] || curl -fsSL https://raw.githubusercontent.com/rawnly/amber/main/install.sh | sh >/dev/null
    rex config reload
    ~/.local/share/rex/amber/bin/amber install --plain

# what quicklook plugins are installed?
list-quicklook:
    qlmanage -m plugins

[macos]
install-wifi-auto-toggle:
    cp ./wifi-auto-toggle.plist ~/Library/LaunchAgents/mikebianco.wifi-auto-toggle.plist
    rm -f /tmp/wifi-auto-toggle.state
    launchctl bootout gui/$(id -u)/mikebianco.wifi-auto-toggle 2>/dev/null || true
    launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/mikebianco.wifi-auto-toggle.plist

[macos]
install-git-auto-update:
    mkdir -p ~/.config/mbianco ~/Library/LaunchAgents
    install -m 0755 ./.config/mbianco/git-auto-update.zsh ~/.config/mbianco/git-auto-update.zsh
    sed "s|/Users/mike|$HOME|g" ./git-auto-update.plist > ~/Library/LaunchAgents/mikebianco.git-auto-update.plist
    launchctl bootout gui/$(id -u)/mikebianco.git-auto-update 2>/dev/null || true
    launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/mikebianco.git-auto-update.plist

[macos]
uninstall-git-auto-update:
    launchctl bootout gui/$(id -u)/mikebianco.git-auto-update 2>/dev/null || true
    rm -f ~/Library/LaunchAgents/mikebianco.git-auto-update.plist

[linux]
install-git-auto-update:
    install -Dm 0755 ./.config/mbianco/git-auto-update.zsh ~/.config/mbianco/git-auto-update.zsh
    install -Dm 0644 ./omarchy/.config/systemd/user/git-auto-update.service ~/.config/systemd/user/git-auto-update.service
    install -Dm 0644 ./omarchy/.config/systemd/user/git-auto-update.timer ~/.config/systemd/user/git-auto-update.timer
    systemctl --user daemon-reload
    systemctl --user enable --now git-auto-update.timer

[linux]
uninstall-git-auto-update:
    systemctl --user disable --now git-auto-update.timer 2>/dev/null || true
    rm -f ~/.config/systemd/user/git-auto-update.service ~/.config/systemd/user/git-auto-update.timer
    systemctl --user daemon-reload

configure-launchagents:
    just install-wifi-auto-toggle
    just install-git-auto-update

    sudo cp ./pty.plist /Library/LaunchDaemons/mikebianco.pty.plist
    sudo launchctl bootstrap system /Library/LaunchDaemons/mikebianco.pty.plist

[macos]
configure-defaults:
    utiluti manage \
      --type-file "$HOME/.config/utiluti/types.plist" \
      --url-file "$HOME/.config/utiluti/urls.plist"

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

export-orbstack-ca:
    mkdir -p ~/.orbstack/certs
    security find-certificate -a -c "OrbStack Development Root CA" -p > ~/.orbstack/certs/ca.pem.tmp
    test -s ~/.orbstack/certs/ca.pem.tmp
    mv ~/.orbstack/certs/ca.pem.tmp ~/.orbstack/certs/ca.pem
    cat "$(python -m certifi)" ~/.orbstack/certs/ca.pem > ~/.orbstack/certs/bundle.pem.tmp
    mv ~/.orbstack/certs/bundle.pem.tmp ~/.orbstack/certs/bundle.pem

# Drop package-manager / toolchain caches and project build junk older than 30d.
# Safe regenerable state only — not Docker (see clean-docker) and not full mise installs
# wipe (mise prune only removes unreferenced versions).
clean:
    npm cache clean --force
    # `bun pm cache rm` requires a package.json; wipe the package cache without touching global bins
    rm -rf "$HOME/.cache/.bun/install/cache"
    # Wipe pnpm dlx revisions (and legacy macOS cache dir) before `pnpm store prune` so unlinked packages are freed
    rm -rf "$HOME/.cache/pnpm/dlx" "$HOME/Library/Caches/pnpm"
    rm -rf "$HOME/Library/Caches/node-gyp" "$HOME/.cache/yarn"

    # Python
    # Long-lived `uvx` MCP servers hold ~/.cache/uv/.lock; fail fast instead of hanging 300s
    UV_LOCK_TIMEOUT=3 uv cache clean || echo "Skipping uv cache clean (cache locked by running uv/uvx processes; re-run with \`uv cache clean --force\` if desired)"
    pip cache purge
    # Centralized PYTHONPYCACHEPREFIX accumulates orphaned bytecode from deleted venvs/uvx envs
    rm -rf "$HOME/.cache/pycache" "$HOME/Library/Caches/pip" "$HOME/.cache/pyright-python"

    # Go, Rust, Zig & CLI caches
    go clean -cache -testcache -modcache
    rm -rf "$HOME/.cargo/registry/cache" "$HOME/.cargo/registry/src"
    rm -rf "$HOME/.cache/zig" "$HOME/.cache/gh" "$HOME/.cache/pre-commit"
    rm -rf "$HOME/Library/Caches/trivy" "$HOME/.cache/trivy"

    # Headless browser binaries (reinstalled on demand; preserves chrome-devtools-mcp/chrome-profile logins)
    rm -rf "$HOME/.cache/ms-playwright" "$HOME/Library/Caches/ms-playwright"
    rm -rf "$HOME/.cache/camoufox" "$HOME/Library/Caches/camoufox"
    rm -rf "$HOME/.cache/puppeteer" "$HOME/Library/Caches/Cypress"

    # Toolchain managers
    mise cache prune
    mise prune
    brew autoremove
    brew cleanup --prune=all

    # Project build artifacts (node_modules, .venv, target, etc.) untouched for 30+ days
    if [[ -d "$HOME/Projects" ]]; then kondo -o 30d -a "$HOME/Projects"; fi

    # Run after kondo + mise + dlx cleanup so newly unlinked store packages and stale pnpm metadata are pruned
    pnpm store prune
    pnpm cache prune

# Reclaim Docker/OrbStack disk (dangling images, stopped containers, build cache,
# unused volumes). Prompts once; does not remove tagged in-use images (-a would).
clean-docker:
    docker system prune --volumes
    docker builder prune

# Configure Docker defaults: compact `docker ps` everywhere; cap daemon json-file logs.
# Daemon file: OrbStack ~/.orbstack/config/docker.json on macOS, /etc/docker/daemon.json on Linux.
# containerd-snapshotter is the Docker 29+ default on fresh installs, so we don't set it.
[script]
set-docker-config:
    mkdir -p "$HOME/.docker"
    [[ -f "$HOME/.docker/config.json" ]] || echo '{}' > "$HOME/.docker/config.json"
    yq -i -o json '.psFormat = "table {{ "{{" }}.ID}}\t{{ "{{" }}.Image}}\t{{ "{{" }}.Names}}"' "$HOME/.docker/config.json"

    daemon_patch='
    		.log-driver = "json-file" |
    		.log-opts.max-size = "10m" |
    		.log-opts.max-file = "3"
    '

    if [[ "$OSTYPE" == "darwin"* ]]; then
    		daemon_json="$HOME/.orbstack/config/docker.json"
    		mkdir -p "${daemon_json:h}"
    		[[ -f "$daemon_json" ]] || echo '{}' > "$daemon_json"
    		yq -i -o json "$daemon_patch" "$daemon_json"
    else
    		# pipe via user yq so sudo secure_path doesn't drop mise binaries
    		daemon_json="/etc/docker/daemon.json"
    		sudo mkdir -p "${daemon_json:h}"
    		{ sudo cat "$daemon_json" 2>/dev/null || echo '{}'; } | yq -o json "$daemon_patch" | sudo tee "$daemon_json" >/dev/null
    fi

    if [[ "$OSTYPE" == "darwin"* ]]; then
    		for host in ${DOCKER_HOSTS:-}; do
    				docker context create "$host" --docker "host=ssh://$host@$host.lan" 2>/dev/null || true
    		done
    		if command -v orb >/dev/null; then
    				orb restart docker
    		fi
    elif command -v systemctl >/dev/null && systemctl is-active --quiet docker; then
    		sudo systemctl reload docker 2>/dev/null || sudo systemctl restart docker 2>/dev/null || true
    fi


