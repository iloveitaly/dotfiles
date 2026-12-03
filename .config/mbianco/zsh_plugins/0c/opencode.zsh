# gtime opencode completion > /dev/null
# 0.41user 0.05system 0:00.73elapsed 64%CPU
#
# Cache in 0c/ since the yargs script defines `_opencode_yargs_completions`
# (and has a quote typo in its upstream loadautofunc guard).

name="opencode"
plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_$name"

if (( $+commands[opencode] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    opencode completion >| "$cache_file" || command rm -f "$cache_file"
  fi
  if [[ -s "$cache_file" ]]; then
    source "$cache_file"
    compdef _opencode_yargs_completions opencode
  fi
fi
