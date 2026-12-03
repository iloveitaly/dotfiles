# make sure you execute this *after* asdf or other version managers are loaded

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_rg"

if (( $+commands[rg] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    rg --generate=complete-zsh >| "$cache_file" || command rm -f "$cache_file"
  fi

  # rg completion script cannot be executed directly
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
