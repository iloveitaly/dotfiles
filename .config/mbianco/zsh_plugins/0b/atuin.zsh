# `atuin gen-completions --shell zsh`: ~10.6 ms (203 KB #compdef atuin).
# Cache on disk and autoload via fpath in 0b/; `atuin init` stays in 0c/atuin.zsh.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_atuin"

if (( $+commands[atuin] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    atuin gen-completions --shell zsh >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
