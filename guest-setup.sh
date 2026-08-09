#!/usr/bin/env bash
# Runs inside the VM. Idempotent — re-run after a config change with:
#
#   bastille setup
#
# Reads the same bastille.conf the host side does; the repo is inside the shared
# mount, so both sides see one config.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BIN="$HOME/.local/bin"
export PATH="$BIN:$PATH"

PROJECTS=""; GUEST_TOOLS=""; LOGIN_SHELL=""; UV_TOOLS=""
DOTFILES=""; DOTFILE_LINKS=""; TMUX_PLUGINS=false

# The rendered config, not bastille.conf: $HOME differs between host and guest,
# so only fully-resolved absolute paths are meaningful on this side.
CONF="$HERE/.bastille.rendered.conf"
[ -f "$CONF" ] || { echo "guest-setup: no rendered config — run 'bastille setup' from the host" >&2; exit 1; }
# shellcheck disable=SC1090
. "$CONF"

mkdir -p "$BIN"

# Fetch a release binary straight from GitHub, checksum-verified. Deliberately
# not `curl … | sh`: vendor installers routinely detect a non-tty stdin and exit
# without a word, which under `set -e` kills provisioning silently mid-run.
gh_release_bin() { # repo binary_name
  local repo="$1" name="$2" tag asset tmp
  tag=$(curl -fsSL "https://api.github.com/repos/$repo/releases/latest" \
        | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
  asset="$name-$(uname -m)-unknown-linux-gnu.tar.gz"
  tmp=$(mktemp -d)
  curl -fsSL "https://github.com/$repo/releases/download/$tag/$asset"        -o "$tmp/a.tgz"
  curl -fsSL "https://github.com/$repo/releases/download/$tag/$asset.sha256" -o "$tmp/a.sha256"
  ( cd "$tmp" && awk '{print $1"  a.tgz"}' a.sha256 | sha256sum -c - >/dev/null )
  tar -xzf "$tmp/a.tgz" -C "$tmp"
  install -m755 "$(find "$tmp" -type f -name "$name" | head -1)" "$BIN/$name"
  rm -rf "$tmp"
}

# ------------------------------------------------------------------ toolchain
command -v uv     >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh
command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash

for tool in $GUEST_TOOLS; do
  command -v "$tool" >/dev/null && continue
  case "$tool" in
    starship) curl -sS https://starship.rs/install.sh | sh -s -- -y -b "$BIN" ;;
    atuin)    gh_release_bin atuinsh/atuin atuin ;;
    *) echo "guest-setup: unknown GUEST_TOOLS entry '$tool'" >&2; exit 1 ;;
  esac
done

for tool in $UV_TOOLS; do "$BIN/uv" tool install --force "$tool"; done

# An agent spawns hooks, and tmux runs its command line, through shells that
# never source an interactive rc. Anything invoked by bare name has to be on the
# system PATH or it fails silently.
for b in claude $(for t in $UV_TOOLS; do basename "$t"; done); do
  [ -x "$BIN/$b" ] && sudo ln -sfn "$BIN/$b" "/usr/local/bin/$b"
done

# ------------------------------------------------------------------- dotfiles
if [ -n "$DOTFILES" ]; then
  [ -d "$DOTFILES" ] || { echo "guest-setup: DOTFILES not readable at $DOTFILES" >&2; exit 1; }
  for pair in $DOTFILE_LINKS; do
    src="$DOTFILES/${pair%%:*}"; dest="$HOME/${pair#*:}"
    [ -e "$src" ] || { echo "guest-setup: no such dotfile: $src" >&2; exit 1; }
    mkdir -p "$(dirname "$dest")"
    ln -sfn "$src" "$dest"
  done
fi

if [ -n "$LOGIN_SHELL" ]; then
  want="$(command -v "$LOGIN_SHELL" || true)"
  [ -n "$want" ] || { echo "guest-setup: LOGIN_SHELL '$LOGIN_SHELL' not installed" >&2; exit 1; }
  [ "$(getent passwd "$USER" | cut -d: -f7)" = "$want" ] || sudo chsh -s "$want" "$USER"
  # zsh sources .zshrc only when interactive; .zshenv is sourced always, which is
  # what makes `zsh -c` and ssh-invoked commands find ~/.local/bin.
  [ "$LOGIN_SHELL" = zsh ] && printf 'export PATH="$HOME/.local/bin:$PATH"\n' > "$HOME/.zshenv"
fi

# Per-machine settings live here in many dotfile setups, and the guest home is
# not shared, so this file is the VM's own.
mkdir -p "$HOME/build/cargo-target"
cat > "$HOME/.zshrc_includes" <<'EOF'
# VM-local. Not shared with the host.
# Keep hot build trees off virtiofs: slow for many-small-file writes, and a
# shared target/ collides with builds run on the host against the same repo.
export CARGO_TARGET_DIR="$HOME/build/cargo-target"
EOF

# The shared directory's own .claude/ rides in on the mount, so project settings,
# hooks and CLAUDE.md apply here. The USER-level ~/.claude/settings.json does
# not — that lives in the host home, which is deliberately not mounted. Merged
# rather than copied, since the agent writes its own keys into that file.
mkdir -p "$HOME/.claude"
seed="$HERE/guest-claude-settings.json"
existing="$HOME/.claude/settings.json"
if [ -f "$seed" ]; then
  [ -f "$existing" ] || echo '{}' > "$existing"
  jq -s '.[0] * .[1]' "$existing" "$seed" > "$existing.tmp" && mv "$existing.tmp" "$existing"
fi

# ----------------------------------------------------------------- tmux + tpm
if [ "$TMUX_PLUGINS" = true ]; then
  TPM="$HOME/.tmux/plugins/tpm"
  [ -d "$TPM" ] || git clone -q https://github.com/tmux-plugins/tpm "$TPM"
  tmux new-session -d -s _setup 2>/dev/null || true   # install needs a live server
  "$TPM/bin/install_plugins" >/dev/null
  tmux kill-session -t _setup 2>/dev/null || true
  tmux kill-server 2>/dev/null || true
fi

# ---------------------------------------------------------------------- check
echo
echo "claude:  $(command -v claude) $(claude --version 2>/dev/null)"
echo "shell:   $(getent passwd "$USER" | cut -d: -f7)"
[ -n "$UV_TOOLS" ] && echo "uv tools: $(for t in $UV_TOOLS; do basename "$t"; done | tr '\n' ' ')"
[ "$TMUX_PLUGINS" = true ] && echo "plugins: $(ls "$HOME/.tmux/plugins" | tr '\n' ' ')"
exit 0
