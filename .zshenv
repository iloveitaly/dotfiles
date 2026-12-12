# - Always executed in all shell types
# - Initialize agent command environments here or any configuration you always want to load
# - test with `env -i HOME="$HOME" USER="$USER" TERM=xterm-256color zsh -l -c 'which fzf mise'`

# interactive shells use .zshrc too, so short-circuit early
if [[ -o interactive ]]; then
  return 0
fi

# from here on out, we're in a non-interactive shell

# load common utilities for checking if we're in an agent terminal
# shellcheck source=./.config/mbianco/agent-bootstrap
source "${HOME}/.config/mbianco/agent-bootstrap"

# If an agent is running the terminal, load agent config and exit early
if ai_is_agent_terminal; then
  # Only prepend base PATH on the first agent shell; nested agent subshells (e.g. `just`)
  # already inherited PATH and re-sourcing would push Homebrew/user dirs ahead of mise/`_.path`.
  if [[ -z "${AGENT_CONFIGURED:-}" ]]; then
    # shellcheck source=./.config/mbianco/path
    source "${HOME}/.config/mbianco/path"
  fi
  ai_load_agent_configuration

  # simple prompt with pwd and $
  PS1='%~ $ '
  return 0
fi

# Non-interactive subshells (e.g. `just`, git hooks) spawned from an already-activated
# shell inherit PATH and mise tool paths. Re-sourcing path + `mise activate --shims`
# prepends shims and Homebrew ahead of mise tools and `_.path` overrides.
if [[ -n "${MISE_SHELL:-}" ]]; then
  return 0
fi

# even in a non-agent and non-interactive shell (like a rex popup), we want to load the path
# shellcheck source=./.config/mbianco/path
source "${HOME}/.config/mbianco/path"

# In this case, we know we're not in an agent terminal, and we probably at least need access to mise shims
eval "$(mise activate zsh --shims)"
