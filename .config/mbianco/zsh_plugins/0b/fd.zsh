# 100 runs of `fd --gen-completions zsh`: ~1.7 ms/run.
# Note: This may conflict with a system-installed completion.
#
# fpath + #compdef cache — must load in 0b/ before the compinit pivot.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_fd"

if (( $+commands[fd] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    fd --gen-completions zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
