# Rebuild daily in the background, or sooner when 0b/ gained a newer _* completion.
# Existing shells keep their completions.
(
  emulate zsh
  cache_file=${ZINIT[ZCOMPDUMP_PATH]:-${ZDOTDIR:-$HOME}/.zcompdump}

  has_newer_0b=0
  for f in "${HOME}/.config/mbianco/zsh_plugins/0b"/_*(N); do
    if [[ ! -f "$cache_file" || "$f" -nt "$cache_file" ]]; then
      has_newer_0b=1
      break
    fi
  done

  if (( ! has_newer_0b )) && () { (( $# )) } "$cache_file"(Nm-1L+0); then
    exit 0
  fi

  temp_dir=$(mktemp -d "${cache_file}.refresh.XXXXXX") || exit 1
  trap 'rm -rf -- "$temp_dir"' EXIT

  # Clear inherited registrations so removed completions disappear too.
  unset _comps _services _patcomps _postpatcomps _compautos _lastcomp _comp_secure
  autoload -Uz compinit

  # Audit permissions without prompting; publish only a successful rebuild.
  if compinit -i -d "$temp_dir/dump" && [[ -s "$temp_dir/dump" ]]; then
    mv -f -- "$temp_dir/dump" "$cache_file"
  fi
) </dev/null &!
