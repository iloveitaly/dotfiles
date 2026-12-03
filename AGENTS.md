# Creating a zsh completion plugin

Add one `.zsh` file per CLI under the appropriate load directory.

- Use `0b/` for any generated `#compdef <command>` completion whose function name matches `_<command>` (Clap, Cobra, etc.), so `compinit` discovers it via `fpath` and Zsh lazy-autoloads it on `<Tab>` instead of parsing it at startup. Prepend `fpath=("$plugin_dir" $fpath)`; never call `compdef` or `autoload` in `0b/` (`compinit` discovers them at the pivot).
- Use `0c/` (`source` + explicit `compdef <func> <command>`) only when the script must run post-`compinit` (e.g. completer function name differs from `_<command>`, `bashcompinit`/`argcomplete`, or keybinding init like `atuin init`). Explicitly call `compdef <func> <command>` after sourcing: zinit multisrc can skip a generator's trailing registration.
- Guard every plugin with `if (( $+commands[<command>] )); then ... fi` so a missing CLI never slows shell startup or emits errors.

Before deciding whether to cache, benchmark the real generator:

```zsh
gtime <command> completion zsh > /dev/null
```

Prefer caching generated completions in `0b/` (for `#compdef` autoloading) or `0c/` (when sourcing post-`compinit` is required), and refresh periodically (15 days is the local convention) using pure-Zsh glob qualifiers instead of `/usr/bin/find`:

```zsh
plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_<command>"

if (( $+commands[<command>] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    <command> completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
```

In `0c/`, source `"$cache_file"` and call `compdef _<command> <command>` inside `if [[ -s "$cache_file" ]]; then ... fi`.

Record the benchmark result in a short comment above the implementation. Do not add the generated `_<command>` cache file to Git.

Validate both the wrapper and generated completion:

```zsh
zsh -n .config/mbianco/zsh_plugins/0b/<command>.zsh
<command> completion zsh > /private/tmp/<command>-completion
zsh -n /private/tmp/<command>-completion
zsh -fc 'autoload -Uz compinit; compinit -D; source /private/tmp/<command>-completion; [[ ${_comps[<command>]} == _<command> ]]'
```

Inspect `git status --short` before finishing, because this repository may already contain unrelated user changes.

## No host IPs in Git

Never write Tailscale or network host addresses into files that are committed.

- Forbidden in the tree: Tailscale IPv4/IPv6 (`100.x`, `fd7a:…`), LAN/WAN host IPs (e.g. the static ethernet address), and host-specific CIDRs that identify this machine.
- Discover at runtime: `tailscale ip`, `ip -4 addr show <iface>`. Generate listen/bind config in recipes or helpers; do not snapshot the result into the repo.
- In docs and comments, name the interface (`enp5s0`, `tailscale0`) or MagicDNS (`biancobox`), not the address.
- `127.0.0.1` / `0.0.0.0` / `::1` as bind examples are fine. UFW and listeners should key off interface names (`in on tailscale0`, `in on enp5s0`), not a host IP.
