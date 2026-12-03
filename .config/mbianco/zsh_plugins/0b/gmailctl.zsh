# gtime gmailctl completion zsh > /dev/null
# ~14–18 ms — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_gmailctl"

if (( $+commands[gmailctl] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    gmailctl completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
