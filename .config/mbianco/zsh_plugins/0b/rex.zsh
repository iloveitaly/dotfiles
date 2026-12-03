# gtime rex completion zsh > /dev/null: ~0.01s (bundled Rex Beta CLI); cache for 15 days.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_rex"

if (( $+commands[rex] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    rex completion zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
