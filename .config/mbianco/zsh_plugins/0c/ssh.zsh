# `atuin search --cmd-only --filter-mode global --search-mode prefix --exclude-exit 255 --limit 500 -- "ssh "`:
# ~40 ms cold (2026-11-17), <1 ms cached (60s TTL, invalidated on `ssh`); 0 ms shell startup cost.
# Wraps Zsh's built-in _ssh_hosts so Atuin-sourced targets appear alongside ~/.ssh/config hosts.

if (( $+commands[ssh] && $+commands[atuin] )); then
  zmodload -F zsh/datetime b:EPOCHSECONDS 2>/dev/null
  typeset -ga _ssh_atuin_cache=()
  typeset -gi _ssh_atuin_cache_ts=0

  _ssh_atuin_invalidate() {
    [[ $1 == (|[[:space:]]#)(ssh|*/ssh)[[:space:]]* ]] && _ssh_atuin_cache_ts=0
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook preexec _ssh_atuin_invalidate

  # Extract unique ssh destinations from Atuin global history, preserving recency order.
  _ssh_atuin_targets() {
    if (( _ssh_atuin_cache_ts && EPOCHSECONDS - _ssh_atuin_cache_ts < 60 )); then
      reply=("${_ssh_atuin_cache[@]}")
      return
    fi

    emulate -L zsh
    setopt extended_glob

    local -aU out=()
    local -a lines words
    local line dest login_user opt OPTARG
    local -i OPTIND
    local bad_pattern='*[;|&<>()$`*?[:space:]]*'

    # Exclude exit 255 (OpenSSH connection/auth/DNS/option failures) while keeping
    # remote non-zero exits (e.g. 1, 130) and active/imported (-1) sessions.
    lines=(${(f)"$(atuin search --cmd-only --filter-mode global --search-mode prefix --exclude-exit 255 --limit 500 -- "ssh " 2>/dev/null)"})
    for line in "${lines[@]}"; do
      words=(${(z)line})
      [[ "${words[1]:-}" == (ssh|*/ssh) ]] || continue
      words=("${(@Q)words[2,-1]}")

      login_user=""
      OPTIND=1
      # Options from ssh(1); leading ':' silences errors and stops at the destination token.
      while getopts ":46AaCfGgKkMNnqsTtVvXxYyB:b:c:D:E:e:F:I:i:J:L:l:m:O:o:P:p:Q:R:S:W:w:" opt "${words[@]}"; do
        [[ $opt == l ]] && login_user=$OPTARG
      done

      dest="${words[OPTIND]:-}"
      [[ -z "$dest" || "$dest" == (-*|ssh|${~bad_pattern}) ]] && continue
      [[ "$dest" == */* && "$dest" != ssh://* ]] && continue
      [[ -n "$login_user" && "$dest" != (*@*|ssh://*) ]] && dest="${login_user}@${dest}"
      out+=("$dest")
    done

    _ssh_atuin_cache=("${out[@]}")
    _ssh_atuin_cache_ts=$EPOCHSECONDS
    reply=("${out[@]}")
  }

  # Materialize Zsh's autoloaded _ssh_hosts once so we can extend it without losing ~/.ssh/config.
  if (( ! $+functions[_orig_ssh_hosts] )); then
    autoload -Uz _ssh_hosts
    autoload +X _ssh_hosts 2>/dev/null
    (( $+functions[_ssh_hosts] )) && functions[_orig_ssh_hosts]=$functions[_ssh_hosts]
  fi

  _ssh_hosts() {
    setopt localoptions extended_glob
    local -a reply non_uri pass_opts _discard _ssh_atuin_shown=()
    local -aU atuin_matches
    local expl user_prefix
    local ret=1

    [[ $service == (ssh-tunnel|ssh-add-key) ]] && compset -P '*@'

    # Strip caller group/header/ignore flags (-F/-J/-V/-X/-x/-1/-2) so atuin-hosts keeps its own unsorted group.
    () {
      zparseopts -D -E -a _discard 1 2 F: J: V: X: x:
      pass_opts=("$@")
    } "$@"

    _ssh_atuin_targets
    if (( ${#reply} )); then
      non_uri=(${reply:#ssh://*})
      if [[ $service == ssh-keygen || $curcontext == *:option-[LRW]-* || ${IPREFIX#-o} == (#i)(hostname|(local|remote)forward)=* ]]; then
        atuin_matches=(${non_uri#*@})
      elif [[ $IPREFIX == *@ || -n ${opt_args[-l]:-} ]]; then
        # Prioritize hosts seen with the specified user, then other bare hosts.
        [[ $IPREFIX == *@ ]] && user_prefix=${IPREFIX##*[=,> ]} || user_prefix="${opt_args[-l]}@"
        atuin_matches=(
          ${${(M)non_uri:#${(b)user_prefix}*}#${user_prefix}}
          ${non_uri#*@}
        )
        atuin_matches=(${atuin_matches:#})
      elif [[ $service == ssh ]]; then
        atuin_matches=("${reply[@]}")
      else
        atuin_matches=("${non_uri[@]}")
      fi

      if (( ${#atuin_matches} )); then
        _wanted -V atuin-hosts expl 'recent ssh host' \
          compadd -M 'm:{a-zA-Z}={A-Za-z} r:|.=* r:|@=* r:|=*' "${pass_opts[@]}" -a atuin_matches && ret=0
        _ssh_atuin_shown=("${(@b)atuin_matches}")
      fi
    fi

    (( $+functions[_orig_ssh_hosts] )) && _orig_ssh_hosts "$@" && ret=0
    return ret
  }

  compdef _ssh_hosts ssh-tunnel ssh-add-key

  () {
    local cmds='(ssh|scp|sftp|ssh-copy-id|mosh|ssh-tunnel|ssh-add-key)'
    zstyle ':completion:*:ssh:(argument-1|option-[Jl]-1):*' sort false
    zstyle ':completion:*:(sftp|ssh-copy-id|mosh|ssh-tunnel|ssh-add-key):*' sort false
    zstyle ":completion:*:${cmds}:*" group-name ''
    zstyle ":completion:*:${cmds}:*" group-order files atuin-hosts hosts users
    zstyle -e ":completion:*:${cmds}:*:hosts" ignored-patterns \
      'reply=(localhost broadcasthost "ip6-*" github.com gitlab.com "${_ssh_atuin_shown[@]}")'
    zstyle -e ":completion:*:${cmds}:*:users" users \
      '_ssh_atuin_targets; reply=(${(u)${(M)${reply:#ssh://*}:#*@*}%%@*})'
  }
fi
