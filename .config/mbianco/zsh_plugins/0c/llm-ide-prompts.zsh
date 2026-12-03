# gtime llm-ide-rules --show-completion > /dev/null
# ~0.3s (Python/Typer) — cache in 0c/ since the completer is named `_llm_ide_rules_completion`.

plugin_dir="${0:A:h}"
cache_file="$plugin_dir/_llm-ide-rules"

if (( $+commands[llm-ide-rules] )); then
  if () { (( ! $# )) } "$cache_file"(Nm-15L+0); then
    llm-ide-rules --show-completion >| "$cache_file" || command rm -f "$cache_file"
  fi
  if [[ -s "$cache_file" ]]; then
    source "$cache_file"
    # zinit multisrc may skip trailing compdef inside the generated script
    compdef _llm_ide_rules_completion llm-ide-rules
  fi
fi
