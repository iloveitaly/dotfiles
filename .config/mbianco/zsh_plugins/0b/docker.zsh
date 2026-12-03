# make sure you execute this *after* asdf or other version managers are loaded
#
# OrbStack already provides ~/.orbstack/shell/completions/zsh/_docker on fpath.
# Only generate and cache a fallback when OrbStack's completion is absent (e.g. Linux).

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_docker"

if (( $+commands[docker] )) && [[ ! -s ~/.orbstack/shell/completions/zsh/_docker ]]; then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    docker completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
