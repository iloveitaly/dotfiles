# make sure you execute this *after* asdf/mise are loaded
# https://github.com/ohmyzsh/ohmyzsh/tree/master/plugins/swiftpm
#
# fpath + #compdef cache — must load in 0b/ before the compinit pivot.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_swift"

if (( $+commands[swift] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    swift package completion-tool generate-zsh-script >| "$cache_file" || command rm -f "$cache_file"
  fi

  # swift completion script cannot be executed directly, path to completion directory must be specified
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
