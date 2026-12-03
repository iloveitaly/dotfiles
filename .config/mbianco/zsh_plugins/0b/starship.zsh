# starship completions zsh is ~6.7 ms (21 KB #compdef starship).
# Cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_starship"

if (( $+commands[starship] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    starship completions zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
