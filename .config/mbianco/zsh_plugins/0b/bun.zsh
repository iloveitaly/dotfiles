# make sure you execute this *after* asdf or other version managers are loaded

# bun completions are strange: running `bun completions` installs ~/.bun/_bun and does not output the completion source code
# this is a hack until bun fixes their completion setup https://github.com/oven-sh/bun/issues/1272
# this will mutate your zshrc: https://github.com/oven-sh/bun/issues/10897

# https://github.com/ohmyzsh/ohmyzsh/blob/master/plugins/bun/bun.plugin.zsh

() {
  (( $+commands[bun] )) || return 0

  # Match bun's global bin resolution:
  # https://github.com/oven-sh/bun/blob/main/src/install/PackageManager/PackageManagerOptions.zig
  local bun_bin_dir
  if [[ -n "${XDG_CACHE_HOME:-}" ]]; then
    bun_bin_dir="$XDG_CACHE_HOME/.bun/bin"
  else
    bun_bin_dir="$HOME/.bun/bin"
  fi

  # add the binary directory to the path
  export PATH="$bun_bin_dir:$PATH"

  local plugin_dir="$1"
  local cache_file="$plugin_dir/_bun"

  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    SHELL=zsh bun completions >| "$cache_file" || command rm -f "$cache_file"
  fi

  # completion script cannot be executed directly, we must add the folder containing the completion script to the fpath
  [[ -s "$cache_file" ]] && fpath=("$plugin_dir" $fpath)
} "${0:A:h}"
