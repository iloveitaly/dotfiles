# make sure you execute this *after* asdf or other version managers are loaded
#
# OrbStack already provides ~/.orbstack/shell/completions/zsh/_orbctl and _orb on fpath.
# Only generate and cache a fallback when OrbStack's completions are absent.

plugin_dir="${0:A:h}"
orbctl_cache_file="$plugin_dir/_orbctl"
orb_cache_file="$plugin_dir/_orb"

if (( $+commands[orbctl] )) && [[ ! -s ~/.orbstack/shell/completions/zsh/_orbctl ]]; then
  if () { (( ! $# )) } "$orbctl_cache_file"(Nm-15L+0); then
    orbctl completion zsh >| "$orbctl_cache_file" || command rm -f "$orbctl_cache_file"
    (( $+commands[orb] )) && { orb completion zsh >| "$orb_cache_file" || command rm -f "$orb_cache_file"; }
  fi
  [[ -s "$orbctl_cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
