#!/usr/bin/env bash
# Run from the Mac. Checks the box is shaped the way the README claims, before
# any agent is turned loose in it.  ./verify.sh
VM="${CLAUDE_VM:-claude}"
pass=0; fail=0
ok()   { printf '  \033[32mok\033[0m   %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=$((fail+1)); }
in_vm() { limactl shell "$VM" -- "$@" 2>/dev/null; }

echo "== containment =="
# The host home must NOT be reachable. These are the files the mount deliberately omits.
for p in /Users/eric/.ssh /Users/eric/.aws /Users/eric/.claude.json; do
  if in_vm test -e "$p"; then bad "$p is visible in the VM"; else ok "$p not visible"; fi
done
in_vm test -w /Users/eric/projects && ok "projects mount writable" || bad "projects mount not writable"

echo "== mount round-trip =="
stamp="/Users/eric/projects/.cvm-verify.$$"
if in_vm sh -c "echo from-guest > $stamp"; then
  [ "$(cat "$stamp" 2>/dev/null)" = "from-guest" ] && ok "guest write lands on the Mac" || bad "guest write not visible on host"
  owner=$(stat -f '%Su' "$stamp" 2>/dev/null)
  [ "$owner" = "$(id -un)" ] && ok "host-side owner is $owner" || bad "host-side owner is $owner"
  echo from-host > "$stamp"
  [ "$(in_vm cat "$stamp")" = "from-host" ] && ok "host write visible in guest" || bad "host write not visible in guest"
  rm -f "$stamp"
else
  bad "could not write to the mount from the guest"
fi

echo "== toolchain on the non-interactive PATH =="
# This is the one that matters: claude spawns hooks through a shell that never
# sources ~/.zshrc. If mcm-engine is missing here, the hooks silently no-op.
for b in claude mcm-engine tmux zsh git rg; do
  path=$(in_vm command -v "$b")
  [ -n "$path" ] && ok "$b -> $path" || bad "$b not on the non-interactive PATH"
done

echo "== dotfiles =="
shell=$(in_vm getent passwd "$(in_vm id -un)" | cut -d: -f7)
[ "$shell" = /usr/bin/zsh ] && ok "login shell is zsh" || bad "login shell is $shell"
prefix=$(in_vm tmux -f /Users/eric/projects/github/unxmaal/dotfiles/tmux.conf \
           start-server \; show-options -g prefix | awk '{print $2}')
[ "$prefix" = "C-a" ] && ok "tmux prefix is C-a (not a savage)" || bad "tmux prefix is '$prefix'"
in_vm tmux kill-server 2>/dev/null
n=$(in_vm sh -c 'ls ~/.tmux/plugins 2>/dev/null | wc -l')
[ "${n:-0}" -ge 9 ] && ok "$n tmux plugins installed" || bad "only ${n:-0} tmux plugins installed"
in_vm sh -c 'test -L ~/.zshrc && test -L ~/.tmux.conf' && ok "zshrc + tmux.conf symlinked to the repo" || bad "dotfile symlinks missing"
in_vm sh -c 'zsh -ic "true"' >/dev/null 2>&1 && ok "interactive zsh starts clean" || bad "interactive zsh errors on startup"

echo "== knowledge server reachable =="
code=$(in_vm curl -s -m 5 -o /dev/null -w '%{http_code}' http://192.168.8.88:8080/mcp)
[ -n "$code" ] && [ "$code" != 000 ] && ok "mcm-engine responds ($code)" || bad "mcm-engine unreachable from the guest"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
