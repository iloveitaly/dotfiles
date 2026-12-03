# eza has no completion generator; upstream maintains completions/zsh/_eza.
# Note: This may conflict with a system-installed completion.
#
# fpath + #compdef cache — must load in 0b/ before the compinit pivot.

() {
  (( $+commands[eza] )) || return 0

  local plugin_dir="$1"
  local cache_file="$plugin_dir/_eza"

  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    local temporary_file="$cache_file.$$.tmp"

    if curl -fsSL \
      "https://raw.githubusercontent.com/eza-community/eza/main/completions/zsh/_eza" \
      -o "$temporary_file"; then
      mv -f "$temporary_file" "$cache_file"
    else
      command rm -f "$temporary_file"
    fi
  fi

  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
} "${0:A:h}"
