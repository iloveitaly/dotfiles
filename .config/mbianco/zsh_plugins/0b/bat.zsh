# bat --completion zsh is ~5.2ms.
# fpath + #compdef cache — must load in 0b/ before the compinit pivot.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_bat"

if (( $+commands[bat] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    bat --completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
