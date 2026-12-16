# td (@todoist/cli) has no stdout completion generator (`td completion install`
# writes a static @pnpm/tabtab wrapper and edits ~/.zshrc).
# Benchmark (on <Tab>): gtime env COMP_CWORD=1 COMP_LINE="td " COMP_POINT=3 SHELL=zsh td completion-server -- td "" > /dev/null
# 0.27user 0.06system 0:00.26elapsed 128%CPU
#
# Define @pnpm/tabtab's `_td_completion` in 0c/ (0ms startup, dynamic on <Tab>)
# and register explicitly via compdef since the function name differs from `_td`.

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
