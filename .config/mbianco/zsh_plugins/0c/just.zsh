# `just --completions zsh` delegates to `JUST_COMPLETE=zsh just` (~11 ms total).
# Cache the dynamic completer in 0c/ since it defines `_clap_dynamic_completer_just`.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_just"

if (( $+commands[just] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    JUST_COMPLETE=zsh just >| "$cache_file" || command rm -f "$cache_file"
  fi
  if [[ -s "$cache_file" ]]; then
    source "$cache_file"
    compdef _clap_dynamic_completer_just just
  fi
fi
