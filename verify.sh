#!/usr/bin/env bash
# Run from the host: asserts the box is shaped the way the README claims, before
# any agent is turned loose in it.  bastille verify
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

VM_NAME="bastille"; PROJECTS="$HOME/projects"
LOGIN_SHELL=""; UV_TOOLS=""; DOTFILES=""; DOTFILE_LINKS=""
TMUX_PLUGINS=false; VERIFY_URL=""
CONF="${BASTILLE_CONF:-$HERE/bastille.conf}"
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"
PROJECTS="${PROJECTS%/}"

pass=0; fail=0
ok()  { printf '  \033[32mok\033[0m   %s\n' "$1"; pass=$((pass+1)); }
bad() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=$((fail+1)); }
in_vm() { limactl shell "$VM_NAME" -- "$@" 2>/dev/null; }

echo "== containment =="
# The host home must not be reachable. These are what the single mount omits.
for p in "$HOME/.ssh" "$HOME/.aws" "$HOME/.gnupg"; do
  [ -e "$p" ] || continue
  if in_vm test -e "$p"; then bad "$p is visible in the VM"; else ok "${p/#$HOME/~} not visible"; fi
done
in_vm test -w "$PROJECTS" && ok "shared mount writable" || bad "shared mount not writable"

echo "== mount round-trip =="
stamp="$PROJECTS/.bastille-verify.$$"
if in_vm sh -c "echo from-guest > $stamp"; then
  [ "$(cat "$stamp" 2>/dev/null)" = from-guest ] && ok "guest write lands on the host" || bad "guest write not visible on host"
  owner=$(stat -f '%Su' "$stamp" 2>/dev/null || stat -c '%U' "$stamp" 2>/dev/null)
  [ "$owner" = "$(id -un)" ] && ok "host-side owner is $owner" || bad "host-side owner is $owner"
  echo from-host > "$stamp"
  [ "$(in_vm cat "$stamp")" = from-host ] && ok "host write visible in guest" || bad "host write not visible in guest"
  rm -f "$stamp"
else
  bad "could not write to the mount from the guest"
fi

echo "== tools on the non-interactive PATH =="
# The one that matters: an agent spawns hooks through a shell that sources no rc.
# Anything invoked by bare name must resolve here or it fails silently.
for b in claude tmux git rg $LOGIN_SHELL $(for t in $UV_TOOLS; do basename "$t"; done); do
  path=$(in_vm command -v "$b")
  [ -n "$path" ] && ok "$b -> $path" || bad "$b not on the non-interactive PATH"
done

if [ -n "$LOGIN_SHELL" ]; then
  echo "== shell =="
  want=$(in_vm command -v "$LOGIN_SHELL"); got=$(in_vm sh -c 'getent passwd "$(id -un)"' | cut -d: -f7)
  [ "$got" = "$want" ] && ok "login shell is $LOGIN_SHELL" || bad "login shell is $got, wanted $want"
  [ "$LOGIN_SHELL" != zsh ] || { in_vm zsh -ic true >/dev/null 2>&1 \
    && ok "interactive zsh starts clean" || bad "interactive zsh errors on startup"; }
fi

if [ -n "$DOTFILES" ]; then
  echo "== dotfiles =="
  for pair in $DOTFILE_LINKS; do
    dest="${pair#*:}"
    in_vm sh -c "test -L \"\$HOME/$dest\"" && ok "~/$dest linked" || bad "~/$dest not linked"
  done
  # Assert the guest's live prefix matches what the linked config declares,
  # rather than any particular key, so this works for whatever you use.
  conf_prefix=$(sed -n 's/^set -g prefix *//p' "$DOTFILES/tmux.conf" 2>/dev/null | tail -1 | tr -d '^' )
  if [ -n "$conf_prefix" ]; then
    live=$(in_vm sh -c 'tmux start-server \; show-options -g prefix' | awk '{print $2}')
    in_vm tmux kill-server 2>/dev/null
    [ "${live#C-}" = "$(printf '%s' "$conf_prefix" | tr 'A-Z' 'a-z')" ] \
      && ok "tmux prefix is $live, as declared" || bad "tmux prefix is $live, config says $conf_prefix"
  fi
fi

if [ "$TMUX_PLUGINS" = true ]; then
  want=$(grep -c "^set -g @plugin" "$DOTFILES/tmux.conf" 2>/dev/null || echo 0)
  n=$(in_vm sh -c 'ls ~/.tmux/plugins 2>/dev/null | wc -l')
  [ "${n:-0}" -ge "$want" ] && ok "$n tmux plugins installed (config declares $want)" \
    || bad "only ${n:-0} tmux plugins installed, config declares $want"
fi

if [ -n "$VERIFY_URL" ]; then
  echo "== network =="
  code=$(in_vm curl -s -m 5 -o /dev/null -w '%{http_code}' "$VERIFY_URL")
  [ -n "$code" ] && [ "$code" != 000 ] && ok "$VERIFY_URL responds ($code)" \
    || bad "$VERIFY_URL unreachable from the guest"
fi

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
