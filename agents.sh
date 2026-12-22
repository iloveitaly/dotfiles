#!/bin/bash

####################
# AI Configuration #
####################

# playwright-style browser automation & persistent Python CLI/MCP tools
uv tool install 'camoufox[geoip]'
uv tool install notebooklm-mcp-cli
uv tool install clean-workspace
uv tool install lineinfile

# all of the cli coding tools
bun install -g @github/copilot@latest
curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path
curl -fsSL https://claude.ai/install.sh | bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
# macOS: brew install codex (Brewfile); Linux: standalone installer
[[ "$(uname -s)" != "Darwin" ]] && curl -fsSL https://chatgpt.com/codex/install.sh | sh
curl -fsSL https://x.ai/cli/install.sh | bash
curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh | bash
curl -fsSL https://dev.meta.ai/install.sh | bash
curl -fsSL https://opencode.ai/browse/install | bash -s -- --no-setup
curl -fsSL https://dl.google.com/workspace-cli/install.sh | bash

pnpm approve-builds -g

# Antigravity global skills directory bridge
mkdir -p ~/.gemini/config
echo "{\"entries\":[{\"path\":\"$HOME/.agents/skills\"}]}" > ~/.gemini/config/skills.json

SKILLS_AGENTS=(claude-code cursor codex opencode github-copilot gemini-cli antigravity-cli antigravity)

pnpx skills@latest add ast-grep/agent-skill -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add https://github.com/iloveitaly/ai-skills -g --skill '*' --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add blader/humanizer -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add https://github.com/railwayapp/railway-skills -g --skill railway-docs --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add https://github.com/github/awesome-copilot -g --skill gh-cli --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add github/gh-stack -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add github/gh-actions-lock -g --agent "${SKILLS_AGENTS[@]}" -y
pnpm dlx skills add shadcn/ui -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add GoogleChrome/modern-web-guidance -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add https://github.com/anthropics/claude-plugins-official -g --skill skill-creator --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add anthropics/skills -g --skill docx --agent "${SKILLS_AGENTS[@]}" -y
pnpm dlx skills add agavra/tuicr --skill tuicr -g --agent "${SKILLS_AGENTS[@]}" -y
pnpx skills add google-gemini/demolab -g --skill '*' --agent "${SKILLS_AGENTS[@]}" -y

# gwscli only extracts files to --dir (no per-agent symlinks, errors on re-run without --overwrite).
# Stage into a temp dir so `skills add -g` copies to ~/.agents/skills and links all SKILLS_AGENTS idempotently.
if command -v gwscli >/dev/null; then
  gwscli_skills_dir="$(mktemp -d)"
  gwscli skills install --dir "$gwscli_skills_dir"
  pnpx skills add "$gwscli_skills_dir" -g --agent "${SKILLS_AGENTS[@]}" -y
  rm -rf "$gwscli_skills_dir"
fi

# we want to be careful about mcps and only globally install (a) what is not included by default and (b) what is geniunely globally useful 
claude mcp add --transport http grep https://mcp.grep.app

codex mcp add grep --url https://mcp.grep.app

pnpx ~/Projects/javascript/mcp-add --name grep --url https://mcp.grep.app --type http --scope global --clients antigravity

# cursor-agent has it's own browser

mcp-add --name grep --type http --url https://mcp.grep.app --scope global --clients opencode,codex,claude,cursor

# OpenCode Browse MCP across all detected agents — uses `browse install` instead of `mcp-add`
# because it handles OpenCode v2's `mcp.servers` schema, Grok, and browse's own state/registry setup.
browse_bin="$(command -v browse || echo "${XDG_BIN_HOME:-$HOME/.local/bin}/browse")"
[[ -x "$browse_bin" ]] && "$browse_bin" install -y --no-open --no-wait --no-modify-path

