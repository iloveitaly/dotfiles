# gtime tailscale completion zsh > /dev/null: ~0.03s (2026-11-18); cache for 15 days.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_tailscale"

if (( $+commands[tailscale] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    tailscale completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
