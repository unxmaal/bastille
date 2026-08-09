# bastille

A Linux VM to run a coding agent in, with permission prompts disabled, long
enough for it to finish something unsupervised.

One host directory is shared into the VM, writable, at the same absolute path on
both sides. Everything else on the host — SSH keys, cloud credentials, the rest
of `$HOME` — is not mounted and not reachable. The agent gets a whole machine to
be reckless in, and one door out.

Requires [Lima](https://lima-vm.io) 2.2+ and a macOS or Linux host.

## Quick start

```sh
git clone <this repo>            # must land inside the directory you'll share
cd bastille
cp bastille.conf.example bastille.conf
$EDITOR bastille.conf            # at minimum, set PROJECTS

./bastille up                    # create, boot, provision  (~5 min first time)
./bastille verify                # assert the box is what this file claims
./bastille login                 # one-time auth; opens a URL you paste on the host
./bastille run                   # agent, under tmux, in the shared directory
```

`bastille run` starts a tmux session named after the directory, so work survives
ssh drops, sleep, and closing the terminal. Detach and the agent keeps going;
re-run the same command to re-attach. `SESSION=name` runs a second agent against
the same directory. Trailing arguments pass through to the agent:

```sh
./bastille run                        # the shared root
./bastille run path/to/repo           # a subtree
./bastille run . --resume             # extra args go to the agent
```

`bastille down` stops the VM, `bastille destroy` deletes it. Neither touches
anything in the shared directory.

## Configuration

Everything path-shaped lives in `bastille.conf`; nothing in the repo hardcodes a
path. See `bastille.conf.example` for the full annotated list. The ones that
matter:

| Setting | What it does |
| --- | --- |
| `PROJECTS` | The one host directory shared into the VM. The agent's entire blast radius. |
| `VM_NAME` | Lima instance name. |
| `CPUS` / `MEMORY` / `DISK` | VM resources. |
| `DOTFILES`, `DOTFILE_LINKS` | A dotfiles repo to symlink into the guest home, as `src:dest` pairs. |
| `LOGIN_SHELL`, `GUEST_TOOLS` | Guest login shell, and optional extras (`starship`, `atuin`). |
| `TMUX_PLUGINS` | Install tpm and whatever plugins your `tmux.conf` declares. |
| `UV_TOOLS` | Local project directories to `uv tool install` in the guest. |
| `VERIFY_URL` | An endpoint `verify.sh` probes from inside, to prove network reach. |

`AGENT` and `AGENT_ARGS` in the environment override what gets run
(`claude --dangerously-skip-permissions` by default).

Anything the guest must read — this repo, `DOTFILES`, `UV_TOOLS` — has to live
under `PROJECTS`, since that is the only thing mounted. `bastille` refuses to
start if it doesn't.

Re-run `./bastille setup` after any config change. It is idempotent.

## Why there is no sandbox inside the VM

The VM is the box. Adding a `systemd-run` or container confinement layer inside
it would protect a machine that is already disposable — destroy and rebuild is
minutes — while breaking builds in ways that cost real debugging time. Mount
scope is the only confinement worth configuring here.

## What the walls do not cover

**The shared directory is writable and is the entire blast radius.** Anything
written there is written on the host. `rm -rf` inside the VM deletes host files
at host speed. The VM protects the operating system; it does not protect your
work.

What follows from that:

- **The host home is not mounted.** Lima's stock template mounts all of `$HOME`
  read-only, which would expose `~/.ssh`, `~/.aws`, and any credentials sitting
  in config files. This config drops that mount entirely and shares one
  directory instead.
- **No SSH agent forwarding.** The VM can commit but cannot push. If you want it
  to push, give it its own deploy key or a scoped token rather than forwarding
  yours — a force-push escapes the bastille in a way a deleted file does not.
- **Egress is open.** The VM reaches your LAN and the internet. Every `.env`,
  `terraform.tfvars`, and credential under the shared directory is readable and
  exfiltratable. No worse than running on the host, but no better.
- **The undo button is host-side.** Keep snapshots and keep work committed. That
  is the only thing that recovers from a bad unattended run.

## How the two sides fit together

The mount uses the same absolute path in the guest as on the host, so absolute
paths in notes, configs, and agent instructions mean the same thing on both
sides. This is also why the guest reads a *rendered* config rather than
`bastille.conf` directly: `$HOME` differs between host and guest, so only
fully-resolved paths are portable across the mount.

The guest home is separate, so the VM has its own agent credentials, settings,
and session history. Practical consequences:

- Per-project config that lives *inside* the shared directory — `.claude/`,
  `CLAUDE.md`, hooks, permission lists — applies in the VM automatically.
- User-level config in the host's `$HOME` does not. `guest-claude-settings.json`
  seeds the guest's own copy; it is merged rather than copied, since the agent
  writes its own keys into that file.
- Session history is per-machine. `--resume` inside the VM lists only VM
  sessions.
- Hook state files that live in the shared directory *are* shared. Running an
  agent on the host and in the VM against the same directory at the same time
  means they share those counters.

Dotfile links point into the shared mount, so **editing them from inside the VM
edits the originals**. Keep VM-only shell settings in a guest-local include
(`~/.zshrc_includes`), which `guest-setup.sh` writes.

Build trees default to guest-local disk (`CARGO_TARGET_DIR`). virtiofs is slow
for many-small-file work, and a shared `target/` fights with builds run on the
host against the same checkout. Do the same for `node_modules`-heavy work.

## Verifying

`./bastille verify` checks the claims above rather than trusting them:
containment (host credential directories unreachable), the mount round-tripping
in both directions with correct ownership, every configured tool resolving on
the **non-interactive** PATH, dotfile links, the live tmux prefix matching what
your config declares, and `VERIFY_URL` reachability.

That non-interactive PATH check is the one that earns its keep. Agents spawn
hooks through shells that source no rc file, so a tool that works when you type
it can still be missing when a hook invokes it — and hook failures are quiet.

Run it after any config change. A provisioning script that exits 0 is not
evidence; vendor installers piped to a shell have been observed exiting silently
when stdin is not a tty, taking every later step with them while the VM still
reports ready.

## Files

| File | |
| --- | --- |
| `bastille` | Host-side entry point. The only thing you invoke. |
| `bastille.conf.example` | Annotated configuration template. |
| `bastille.yaml.in` | Lima instance template; rendered to `bastille.yaml` on `up`. |
| `guest-setup.sh` | Runs inside the VM. Toolchain, dotfiles, shell, tmux plugins. |
| `verify.sh` | Host-side assertions about the running VM. |
| `guest-claude-settings.json` | User-level agent settings seeded into the guest. |
