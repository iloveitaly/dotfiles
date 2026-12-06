# Enable macOS Firewall with `localias` Access

Enable the built-in macOS Application Firewall (`socketfilterfw`) while keeping `localias`-proxied containers accessible from other devices (LAN / Tailscale).

Because `localias` listens on ports `80`/`443` and proxies to local containers over loopback (`127.0.0.1`), only the `localias` binary itself needs to be allowed—individual container ports can remain bound to loopback.

## Checklist

- [ ] **Sign the local `localias` binary with a stable identity** (so rebuilds don't reset the firewall allow rule)
  - Find the local Apple Development signing identity:
    ```zsh
    security find-identity -v -p codesigning
    ```
  - Sign the binary with a fixed identifier:
    ```zsh
    codesign --force \
      --sign "Apple Development: ..." \
      --identifier "com.localias.cli" \
      "$HOME/Projects/go/localias/bin/localias"
    ```
  - Optional: add the `codesign` step to the `build` target in `$HOME/Projects/go/localias/Justfile`.

- [ ] **Enable the macOS Application Firewall and allow `localias`**
  - Keep **Block all incoming connections** **Off**, **Stealth Mode** **Off** (so `ping` and direct Tailscale NAT traversal aren't disrupted), and **Automatically allow downloaded signed software** **On**.
  - CLI setup:
    ```zsh
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsigned on
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setallowsignedapp on
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode off
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --add "$HOME/Projects/go/localias/bin/localias"
    sudo /usr/libexec/ApplicationFirewall/socketfilterfw --unblockapp "$HOME/Projects/go/localias/bin/localias"
    ```
  - If running a `mise`-installed `localias` binary instead of the local build, add and unblock that binary path too.
  - Optional: wire the firewall defaults into `osx.sh`.

- [ ] **Verify**
  - Confirm state and allowlist:
    ```zsh
    /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate --getallowsigned --getstealthmode --listapps
    ```
  - Verify `localias` is listed as `(Allow incoming connections)`.
  - Test reaching a `localias`-proxied container alias from another device on LAN or Tailscale (e.g. `biancobox`).

## Caveats / Follow-ups

- **Ad-hoc dev binaries**: `mise`-managed `python3` and ad-hoc compiled Go/Rust binaries (`go run`, `go test`, `cargo run`) will trigger Allow/Deny prompts whenever they bind `*` (`0.0.0.0` / `::`), and rebuilds reset ad-hoc approvals. Prefer binding dev servers to `127.0.0.1` unless remote access is needed.
- **Interface scope (public Wi-Fi vs. Tailscale)**: `socketfilterfw` is per-application, not per-interface—allowing `localias` exposes ports `80`/`443` on every network interface (`en0`, `tailscale0`, etc.). If `localias` should only be reachable over Tailscale and blocked on untrusted Wi-Fi, add a `pf` anchor rule blocking `80`/`443` on `en0` while allowing Tailscale (`utun*`).
