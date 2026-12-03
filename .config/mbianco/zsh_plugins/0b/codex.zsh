# gtime codex completion zsh > /dev/null: ~0.04s — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_codex"

if (( $+commands[codex] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    codex completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
