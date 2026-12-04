#!/usr/bin/env zsh

# update all of the llms!
claude update
opencode upgrade
agy update
codex update
grok update
goose update
# muse updates automatically and has no built-in update step

# TODO the rest of them don't really have a plugin update step?
grok plugin update

NODE_NO_WARNINGS=1 code --update-extensions
NODE_NO_WARNINGS=1 cursor --update-extensions

pnpx skills update -g -y

camoufox fetch

