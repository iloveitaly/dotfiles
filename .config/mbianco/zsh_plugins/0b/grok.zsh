# gtime grok completions zsh > /dev/null
# ~0.02s (220 KB #compdef grok) — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_grok"

if (( $+commands[grok] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    grok completions zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
