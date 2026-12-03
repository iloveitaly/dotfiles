# gtime railway completion zsh > /dev/null
# ~0.45–0.65s (966 KB #compdef railway) — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_railway"

if (( $+commands[railway] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    railway completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
