# Why this doesn't use the standard `cache_file` generator pattern:
#   - `td` (@todoist/cli) has no stdout completion generator (`td completion install`
#     writes a static @pnpm/tabtab shim to ~/.config/tabtab/ and mutates ~/.zshrc).
#   - Completions are computed dynamically on <Tab> by `td completion-server`, so
#     there is nothing to cache on disk; we inline @pnpm/tabtab's static zsh shim
#     directly (0ms startup overhead).
# Benchmark (on <Tab>): gtime env COMP_CWORD=1 COMP_LINE="td " COMP_POINT=3 SHELL=zsh td completion-server -- td "" > /dev/null
# 0.27user 0.06system 0:00.26elapsed 128%CPU
#
# Lives in 0c/ with explicit `compdef` because the function is `_td_completion` (not `_td`).

if (( $+commands[td] )); then
  _td_completion() {
    local -a reply
    local si=$IFS

    IFS=$'\n' reply=($(COMP_CWORD="$((CURRENT-1))" COMP_LINE="$BUFFER" COMP_POINT="$CURSOR" SHELL=zsh td completion-server -- "${words[@]}"))
    IFS=$si

    if [[ "${reply[1]}" == "__tabtab_complete_files__" ]]; then
      _files
    elif (( ${#reply} )); then
      _describe 'values' reply
    fi
  }

  compdef _td_completion td
fi
