#!/usr/bin/env bash
# Runs inside the VM. Idempotent — re-run after changing dotfiles or to upgrade:
#
#   limactl shell claude -- /Users/eric/projects/github/unxmaal/claude-vm/guest-setup.sh
#
set -euo pipefail

PROJECTS="/Users/eric/projects"
DOT="$PROJECTS/github/unxmaal/dotfiles"
BIN="$HOME/.local/bin"
# Derived, not hardcoded, so renaming this directory doesn't break the script.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
export PATH="$BIN:$PATH"

[ -d "$DOT" ] || { echo "guest-setup: dotfiles not found at $DOT" >&2; exit 1; }
mkdir -p "$BIN"

# ------------------------------------------------------------------ toolchain
command -v uv       >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh
command -v claude   >/dev/null || curl -fsSL https://claude.ai/install.sh | bash
command -v starship >/dev/null || curl -sS https://starship.rs/install.sh | sh -s -- -y -b "$BIN"

# Not setup.atuin.sh: that installer exits 2 without a word when stdin is not a
# tty, which is every provisioning run. Take the release binary directly.
if ! command -v atuin >/dev/null; then
  tag=$(curl -fsSL https://api.github.com/repos/atuinsh/atuin/releases/latest \
        | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
  asset="atuin-$(uname -m)-unknown-linux-gnu.tar.gz"
  tmp=$(mktemp -d)
  curl -fsSL "https://github.com/atuinsh/atuin/releases/download/$tag/$asset" -o "$tmp/a.tgz"
  curl -fsSL "https://github.com/atuinsh/atuin/releases/download/$tag/$asset.sha256" -o "$tmp/a.sha256"
  ( cd "$tmp" && awk '{print $1"  a.tgz"}' a.sha256 | sha256sum -c - )
  tar -xzf "$tmp/a.tgz" -C "$tmp"
  install -m755 "$(find "$tmp" -type f -name atuin | head -1)" "$BIN/atuin"
  rm -rf "$tmp"
fi

# The hooks in $PROJECTS/.claude/settings.local.json shell out to this.
"$BIN/uv" tool install --force "$PROJECTS/github/unxmaal/mcm-engine" || true

# claude spawns hooks, and tmux runs its command line, through non-interactive
# shells that never source ~/.zshrc. Both binaries have to be on the system PATH
# or the hooks silently fail to fire.
sudo ln -sfn "$BIN/claude"     /usr/local/bin/claude
sudo ln -sfn "$BIN/mcm-engine" /usr/local/bin/mcm-engine

# ------------------------------------------------------------------- dotfiles
# Symlinks into the shared mount: editing these in the VM edits them on the Mac.
mkdir -p "$HOME/.config"
ln -sfn "$DOT/zshrc"                "$HOME/.zshrc"
ln -sfn "$DOT/tmux.conf"            "$HOME/.tmux.conf"
ln -sfn "$DOT/config/starship.toml" "$HOME/.config/starship.toml"

# zshrc sources ~/.zshrc_includes last for per-machine config. The guest home is
# NOT shared, so this file is the VM's own and never touches the Mac's setup.
mkdir -p "$HOME/build/cargo-target"
cat > "$HOME/.zshrc_includes" <<'EOF'
# VM-local. Not shared with the Mac.
# Keep hot build trees off virtiofs: slow for many-small-file writes, and a
# shared target/ collides with builds run on the Mac against the same repo.
export CARGO_TARGET_DIR="$HOME/build/cargo-target"
EOF

# zsh only sources .zshrc when interactive; .zshenv is sourced always, which is
# what makes `zsh -c` and ssh-invoked commands find ~/.local/bin.
cat > "$HOME/.zshenv" <<'EOF'
export PATH="$HOME/.local/bin:$PATH"
EOF

# ~/projects/.claude/ rides in on the mount, so project settings, hooks and
# CLAUDE.md all apply in here. The USER-level ~/.claude/settings.json does not —
# it lives in the Mac's home, which is deliberately not mounted. Seed the guest's
# own copy, once, so it doesn't fight anything claude writes there later.
# Merged, not copied: claude writes its own keys (theme, and more over time) into
# that file, and a plain cp would drop them. The repo file wins for the keys it
# declares, so editing it and re-running is how you change guest defaults.
mkdir -p "$HOME/.claude"
seed="$HERE/guest-claude-settings.json"
existing="$HOME/.claude/settings.json"
[ -f "$existing" ] || echo '{}' > "$existing"
jq -s '.[0] * .[1]' "$existing" "$seed" > "$existing.tmp" && mv "$existing.tmp" "$existing"

[ "$(basename "$SHELL")" = zsh ] || sudo chsh -s /usr/bin/zsh "$USER"

# ----------------------------------------------------------------- tmux + tpm
TPM="$HOME/.tmux/plugins/tpm"
[ -d "$TPM" ] || git clone -q https://github.com/tmux-plugins/tpm "$TPM"
# install_plugins needs a live server to talk to.
tmux new-session -d -s _setup 2>/dev/null || true
"$TPM/bin/install_plugins" >/dev/null
tmux kill-session -t _setup 2>/dev/null || true

# ---------------------------------------------------------------------- check
echo
echo "claude:   $(command -v claude) $(claude --version 2>/dev/null)"
echo "mcm:      $(command -v mcm-engine)"
echo "shell:    $(getent passwd "$USER" | cut -d: -f7)"
echo "prefix:   $(tmux -f "$HOME/.tmux.conf" start-server \; show-options -g prefix 2>/dev/null | awk '{print $2}')"
echo "plugins:  $(ls "$HOME/.tmux/plugins" | tr '\n' ' ')"
tmux kill-server 2>/dev/null || true
