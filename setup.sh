#!/usr/bin/env bash
set -euo pipefail

# Run from the repo so stow picks up .stowrc (--target=~)
cd "$(dirname "$0")"

# Pre-create shared dirs so stow links files inside them instead of
# symlinking the whole dir into the repo (apps write state there)
mkdir -p ~/.config ~/.local/bin ~/.copilot

packages=(zsh tmux nvim ghostty starship editorconfig copilot local)
if [[ "$(uname)" == "Darwin" ]]; then
  packages+=(hammerspoon)
fi

stow "${packages[@]}"
