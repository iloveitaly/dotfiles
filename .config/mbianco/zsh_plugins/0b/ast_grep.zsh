# ast-grep completions is ~5.6ms — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_ast-grep"

if (( $+commands[ast-grep] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    ast-grep completions >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
