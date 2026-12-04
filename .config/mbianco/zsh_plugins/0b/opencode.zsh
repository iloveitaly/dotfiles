# gtime opencode --completions zsh > /dev/null
# 0.05user 0.01system 0:00.04elapsed 134%CPU
#
# Cache on disk and autoload via fpath in 0b/ (`opencode --completions zsh`
# outputs `#compdef opencode` defining `_opencode`).

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_opencode"

if (( $+commands[opencode] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    opencode --completions zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
