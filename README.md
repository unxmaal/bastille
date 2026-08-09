# bastille

A Linux VM for running a coding agent with permission prompts disabled, long
enough to finish work unsupervised.

One host directory is shared into the VM, writable, at the same absolute path on
both sides. Nothing else from the host is mounted. SSH keys, cloud credentials,
and the rest of `$HOME` are unreachable from inside.

Requires [Lima](https://lima-vm.io) 2.2 or later, on a macOS or Linux host.

## Quick start

Clone this repo to a location inside the directory that will be shared, then:

```sh
cd bastille
cp bastille.conf.example bastille.conf
$EDITOR bastille.conf            # at minimum, set PROJECTS

./bastille up                    # create, boot, provision (about 5 minutes first run)
./bastille verify                # assert the VM matches the claims below
./bastille login                 # one-time auth; prints a URL to open on the host
./bastille run                   # agent, under tmux, in the shared directory
```

`bastille run` starts a tmux session named after the directory. The session
survives ssh drops, host sleep, and a closed terminal. Detaching leaves the agent
running; re-running the same command re-attaches to it. `SESSION=name` starts a
second agent against the same directory. Trailing arguments pass through to the
agent.

```sh
./bastille run                        # the shared root
./bastille run path/to/repo           # a subtree
./bastille run . --resume             # extra arguments go to the agent
```

`bastille down` stops the VM. `bastille destroy` deletes it. Neither touches
anything in the shared directory.

## Configuration

All paths are set in `bastille.conf`; nothing in the repo hardcodes one.
`bastille.conf.example` carries the annotated list. The settings that change
behavior most:

| Setting | Effect |
| --- | --- |
| `PROJECTS` | The one host directory shared into the VM. The agent's entire blast radius. |
| `VM_NAME` | Lima instance name. |
| `CPUS` / `MEMORY` / `DISK` | VM resources. |
| `DOTFILES`, `DOTFILE_LINKS` | A dotfiles repo to symlink into the guest home, as `src:dest` pairs. |
| `LOGIN_SHELL`, `GUEST_TOOLS` | Guest login shell, and optional extras (`starship`, `atuin`). |
| `TMUX_PLUGINS` | Install tpm and the plugins declared in the linked `tmux.conf`. |
| `UV_TOOLS` | Local project directories to `uv tool install` in the guest. |
| `VERIFY_URL` | An endpoint `verify.sh` probes from inside the guest to prove network reach. |

`AGENT` and `AGENT_ARGS` in the environment override the command that runs. The
default is `claude --dangerously-skip-permissions`.

Anything the guest reads must live under `PROJECTS`, since that is the only
directory mounted: this repo, `DOTFILES`, and every `UV_TOOLS` entry. `bastille`
refuses to start otherwise.

Run `./bastille setup` after any config change. It is idempotent.

## No sandbox inside the VM

The VM is the box. A `systemd-run` or container confinement layer inside it would
protect a machine that is already disposable, since destroy and rebuild take
minutes, while breaking builds in ways that cost debugging time. Mount scope is
the only confinement configured here.

## What the VM does not protect

The shared directory is writable and is the entire blast radius. Anything written
there is written on the host. An `rm -rf` inside the VM deletes host files at host
speed. The VM protects the operating system, not the work.

Four consequences follow.

- The host home is not mounted. Lima's stock template mounts all of `$HOME`
  read-only, which would expose `~/.ssh`, `~/.aws`, and credentials stored in
  config files. This template drops that mount and shares one directory instead.
- No SSH agent forwarding. The VM can commit but cannot push. Pushing requires
  giving the VM its own deploy key or a scoped token. A force-push escapes the
  bastille; a deleted file does not.
- Egress is open. The VM reaches the local network and the internet. Every
  `.env`, `terraform.tfvars`, and credential under the shared directory is
  readable and can be sent out. This matches running the agent on the host.
- The undo button is host-side. Snapshots and committed work are the only
  recovery from a bad unattended run.

## Host and guest

The mount uses the same absolute path in the guest as on the host, so absolute
paths in notes, configs, and agent instructions refer to the same file from
either side. The guest reads a rendered copy of the config rather than
`bastille.conf` directly, because `$HOME` differs between host and guest and only
fully-resolved paths survive the crossing.

The guest home is separate, so the VM holds its own agent credentials, settings,
and session history. That split determines which config crosses and which does
not.

- Per-project config stored inside the shared directory applies in the VM
  automatically: `.claude/`, `CLAUDE.md`, hooks, and permission lists.
- User-level config in the host's `$HOME` does not.
  `guest-claude-settings.json` seeds the guest's own copy, merged rather than
  copied, since the agent writes its own keys into that file.
- Session history is per-machine. `--resume` inside the VM lists VM sessions
  only.
- Hook state files stored in the shared directory are shared. An agent on the
  host and an agent in the VM, running against the same directory at the same
  time, share those counters.

Dotfile links point into the shared mount, so editing them from inside the VM
edits the originals. VM-only shell settings belong in a guest-local include,
`~/.zshrc_includes`, which `guest-setup.sh` writes.

Build trees default to guest-local disk via `CARGO_TARGET_DIR`. virtiofs is slow
for many-small-file work, and a shared `target/` collides with builds run on the
host against the same checkout. The same applies to `node_modules`-heavy work.

## Verifying

`./bastille verify` tests the claims above rather than trusting them: host
credential directories unreachable, the mount round-tripping in both directions
with correct ownership, every configured tool resolving on the non-interactive
PATH, dotfile links present, the live tmux prefix matching the linked config, and
`VERIFY_URL` reachable.

The non-interactive PATH check is the one that catches silent failures. Agents
spawn hooks through shells that source no rc file, so a tool that resolves when
typed at a prompt can be absent when a hook invokes it, and a failed hook
produces no output.

Run it after any config change. Exit status 0 from a provisioning script is not
evidence: vendor installers piped to a shell have been observed exiting silently
when stdin is not a tty, skipping every later step while the VM still reports
ready.

## Files

| File | Contents |
| --- | --- |
| `bastille` | Host-side entry point. The only command invoked directly. |
| `bastille.conf.example` | Annotated configuration template. |
| `bastille.yaml.in` | Lima instance template, rendered to `bastille.yaml` on `up`. |
| `guest-setup.sh` | Runs inside the VM. Toolchain, dotfiles, shell, tmux plugins. |
| `verify.sh` | Host-side assertions about the running VM. |
| `guest-claude-settings.json` | User-level agent settings seeded into the guest. |
