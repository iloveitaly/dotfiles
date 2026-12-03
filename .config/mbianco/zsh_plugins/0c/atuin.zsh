# Load after fzf's key-bindings (0b) so Atuin owns Ctrl-R.
# Completions live in 0b/atuin.zsh via fpath.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_atuin-init"

if (( $+commands[atuin] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    atuin init zsh --disable-up-arrow >| "$cache_file" || command rm -f "$cache_file"
  fi
  [[ -s "$cache_file" ]] && source "$cache_file"
fi
