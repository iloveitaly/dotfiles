# leaf has no completion generator; upstream maintains completions/_leaf.
# Prefer the local Amber plugin checkout when present (<0.1ms, updated via
# `amber update`); fall back to caching from GitHub on hosts without Amber.

() {
  (( $+commands[leaf] )) || return 0

  local amber_completions="${XDG_DATA_HOME:-$HOME/.local/share}/rex/plugins/DeepanshuMishraa/leaf/completions"
  if [[ -s "$amber_completions/_leaf" ]]; then
    fpath=("$amber_completions" $fpath)
    return 0
  fi

  local plugin_dir="$1"
  local cache_file="$plugin_dir/_leaf"

  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    local temporary_file="$cache_file.$$.tmp"

    if curl -fsSL \
      "https://raw.githubusercontent.com/DeepanshuMishraa/leaf/main/completions/_leaf" \
      -o "$temporary_file"; then
      mv -f "$temporary_file" "$cache_file"
    else
      command rm -f "$temporary_file"
    fi
  fi

  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
} "${0:A:h}"
