# gtime fm --generate-completion-script=zsh > /dev/null: ~0.01s — cache for 15 days and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_fm"

if (( $+commands[fm] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    fm --generate-completion-script=zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
