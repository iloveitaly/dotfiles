# Shared environment setup for hyper-focus scripts (executed non-interactively,
# often with minimal env or as root, without ~/.zshrc loaded).
export USER=mike
export HOME=/Users/$USER
export PATH="$HOME/.local/bin:/sbin:/usr/sbin:/opt/homebrew/bin:$PATH"

focus_activate_mise() {
  if [[ -x "$HOME/.local/bin/mise" ]]; then
    eval "$("$HOME/.local/bin/mise" activate zsh --shims 2>/dev/null)"
  fi
}
