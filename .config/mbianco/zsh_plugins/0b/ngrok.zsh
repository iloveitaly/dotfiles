# gtime ngrok completion zsh > /dev/null
# 0.01user 0.02system 0:00.08elapsed — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_ngrok"

if (( $+commands[ngrok] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    ngrok completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
