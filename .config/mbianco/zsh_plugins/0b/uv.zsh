# gtime uv generate-shell-completion zsh > /dev/null
# ~0.02s (569 KB for uv) — cache on disk and autoload via fpath in 0b/.

plugin_dir="${0:A:h}"
uv_cache_file="$plugin_dir/_uv"
uvx_cache_file="$plugin_dir/_uvx"

if (( $+commands[uv] )); then
  if () { (( ! $# )) } "$uv_cache_file"(Nm-15L+0); then
    uv generate-shell-completion zsh >| "$uv_cache_file" || command rm -f "$uv_cache_file"
    (( $+commands[uvx] )) && { uvx --generate-shell-completion zsh >| "$uvx_cache_file" || command rm -f "$uvx_cache_file"; }
  fi
  [[ -s "$uv_cache_file" ]] && fpath=("$plugin_dir" $fpath)
fi
