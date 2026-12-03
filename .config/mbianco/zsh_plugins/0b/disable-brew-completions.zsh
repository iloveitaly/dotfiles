# Avoid loading the builtin git and docker completions (prefer richer ones
# from other plugins). Same idea for swift.
# https://mikebian.co/git-completions-tooling-on-the-command-line/
#
# Runs in 0b/ so these are gone before the wait'0b' compinit pivot.

() {
  local brew_prefix="${HOMEBREW_PREFIX:-/opt/homebrew}"
  [[ -d "$brew_prefix/share/zsh" ]] || return 0

  local -a targets=(
    "$brew_prefix/share/zsh/site-functions/_git"(N)
    "$brew_prefix/share/zsh/site-functions/_docker"(N)
    "$brew_prefix/share/zsh/functions/_swift"(N)
  )
  (( $#targets )) && command rm -f -- "${targets[@]}" 2>/dev/null
}
