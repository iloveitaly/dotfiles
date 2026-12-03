# gtime op completion zsh > /dev/null
# ~0.06s cold — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_op"

if (( $+commands[op] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    op completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)

  # load plugins configuration
  if [[ -f ~/.config/op/plugins.sh ]]; then
    source ~/.config/op/plugins.sh
  fi
fi
