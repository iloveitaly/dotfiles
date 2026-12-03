# gtime procs --gen-completion-out zsh > /dev/null
# ~8 ms — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_procs"

if (( $+commands[procs] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    procs --gen-completion-out zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
