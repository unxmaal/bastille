# bastille

A Linux VM to run Claude Code in, with `--dangerously-skip-permissions`, long
enough to finish something unsupervised. `~/projects` is shared with the Mac.

## Setup

```sh
limactl create --name=claude ./claude-vm.yaml
limactl start claude
limactl shell claude -- claude        # one-time OAuth; open the printed URL on the Mac
```

Then:

```sh
./cvm                       # ~/projects, the usual case — session named "projects"
./cvm ~/projects/some/repo  # or a subtree
```

`CVM_SESSION=foo cvm` to run a second agent against the same directory.

`cvm` starts the VM if needed, drops into the project directory, and runs claude
under tmux. Detach with `C-a d`; re-run `cvm` on the same directory to re-attach.
Extra args pass through (`cvm . --resume`).

`./verify.sh` asserts the box is shaped the way this file claims — containment,
mount round-trip, PATH, dotfiles, knowledge server. Run it after any change.

## Naming

The project is **bastille**. Two things still say otherwise and are safe to leave
until you want to deal with them:

- The **directory** is still `claude-vm/`. `guest-setup.sh` and `cvm` locate
  themselves at runtime, so renaming it breaks exactly one line — the
  `exec …/guest-setup.sh` path in the `provision` block of `claude-vm.yaml`.
- The **Lima instance** is named `claude` (`limactl list`). Lima has no rename;
  changing it means recreating the VM and logging in again. `CLAUDE_VM=name`
  overrides the instance `cvm` talks to if you ever do.

## Dotfiles

`~/projects/github/unxmaal/dotfiles` is already inside the mount, so the VM reads
it directly. `guest-setup.sh` symlinks the same three files the Mac uses —
`zshrc`, `tmux.conf`, `config/starship.toml` — and makes zsh the login shell. So
the prefix in there is `C-a`, same as everywhere else, with all nine tpm plugins
installed.

Those symlinks point into the shared mount: **editing them from the VM edits the
Mac's config.** The per-machine escape hatch your zshrc already sources,
`~/.zshrc_includes`, is guest-local and holds VM-only settings.

Not carried over: the i3/rofi/picom/ranger configs (no GUI in here), `.wezterm.lua`
(the terminal runs on the Mac), and `vimrc` (the Mac doesn't use the repo copy
either). `starship.toml` in the repo is byte-identical to the one on the Mac.

Re-run after changing dotfiles or to pick up new tool versions:

```sh
limactl shell claude -- ~/projects/github/unxmaal/claude-vm/guest-setup.sh
```

Running `cvm` from inside tmux on the Mac nests two sessions that both answer to
`C-a`. The outer wins; reach the inner one with `C-a a` (`send-prefix`,
`tmux.conf:49`).

## No sandbox inside the VM

The VM is the bastille. Adding a `systemd-run` confinement layer inside it would
protect a machine that is already disposable — `limactl delete claude` and a
rebuild is minutes — while breaking builds in ways that cost real debugging
time. Mount scope is the only confinement worth configuring here.

## What the walls do not cover

**`/Users/eric/projects` is mounted writable and is the entire blast radius.**
Anything written there is written on the Mac. `rm -rf` inside the VM deletes host
files at host speed. The VM protects the operating system; it does not protect
the 121 GB of work.

What follows from that:

- **The host home is not mounted.** The stock Lima template mounts all of `~`
  read-only, which would expose `~/.ssh`, `~/.aws`, and `~/.claude.json` (which
  currently holds a Home Assistant long-lived token and a cleartext password).
  This config drops that mount entirely.
- **No SSH agent forwarding**, so the VM cannot push to your remotes. It can
  still commit locally. If you want it to push, give it its own deploy key or a
  scoped `gh` token rather than forwarding yours — a force-push escapes the
  bastille in a way a deleted file does not.
- **Egress is open.** The VM reaches the LAN and the internet. Every `.env`,
  `terraform.tfvars`, and credential sitting anywhere under `~/projects` is
  readable and exfiltratable. That is no worse than running on the Mac, but the
  VM does not improve it.
- **The real undo button is host-side.** Keep Time Machine local snapshots on
  (`tmutil listlocalsnapshots /`), and keep work committed. That is the only
  thing that recovers from a bad unattended run.

## Paths and shared state

The mount uses the same absolute path in the guest, `/Users/eric/projects`, so
absolute paths in rules, handoffs, and `settings.local.json` work on both sides.
The guest home is separate (`/home/eric.guest`), so the VM has its own
`~/.claude`, its own credentials, and its own session history.

Running from `~/projects` itself, which is the normal case here, means
`~/projects/.claude/` rides in on the mount: project settings, permissions,
hooks, and `CLAUDE.md` all apply in the VM unchanged.

The **user-level** `~/.claude/settings.json` does not — that one lives in the
Mac's home, which is deliberately not mounted. `guest-claude-settings.json` in
this repo seeds the guest's copy (`effortLevel: high`, `tui: fullscreen`); it is
merged rather than copied, since claude writes its own keys into that file. Edit
the repo file and re-run `guest-setup.sh` to change guest defaults.

Session history is also per-machine: `--resume` in the VM lists only VM
sessions, and auto-memory under `~/.claude/projects/.../memory/` stays on the
Mac. The knowledge that matters crosses via mcm-engine over HTTP anyway.

`~/projects/.claude/settings.local.json` is inside the mount, so the mcm-engine
hooks activate in the VM automatically — that's why `mcm-engine` is installed in
the guest. Those hooks write `.claude/mcp-enforcement-state.json`, which is
shared: running Claude on the Mac and in the VM against `~/projects` at the same
time gives them one enforcement counter between them. The knowledge DB is not
affected — it lives on the mcm-engine server over HTTP, not in the mount.

Build trees: `CARGO_TARGET_DIR` points at guest-local disk. virtiofs is slow for
many-small-file work, and a shared `target/` would fight with builds run on the
Mac against the same checkout. Do the same for `node_modules`-heavy work if it
drags.

## Sizing

6 vCPU / 12 GiB / 60 GiB disk, against a 10-core, 32 GB host. The VM was 2.9 GB
on disk after provisioning.

The disk is sparse, and it lives in `~/.lima`, which churns. If free space starts
disappearing again, check `tmutil listlocalsnapshots /` before believing a delete
freed anything — APFS snapshots pin deleted blocks, and 17 hourly snapshots once
hid 99 GB.
