plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_ov"

if (( $+commands[ov] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    ov --completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi

  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
