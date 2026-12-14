# Sandbox inventory

`sandbox/inventory.jsonc` is the non-secret source of truth for Proxmox
sandbox VMs: VMID, MAC, intended DHCP IP, DNS name, trust boundary, projects,
and client-key names.

Plaintext secrets are local-only and gitignored:

```text
sandbox/private/secrets.jsonc
```

Commit only the encrypted form:

```text
sandbox/secrets.age
```

The `.gitignore` covers `sandbox/private/` and `sandbox/**/*.secret.jsonc`.
Never put an OpenCode password or provider token in `inventory.jsonc`.

## Current scope

There is one trust boundary, `default`. All current sandboxes share it. Split
into per-boundary VMs and per-boundary secrets when the boundaries are defined.

`projects` is the human-readable record. The provisioning source of truth is
`sandbox/hosts.nix`, which maps the CloudInit hostname to what to clone
(name/repo/path/branches); the image bakes it in. Deploy-key names are not in
either file: `sandbox/secrets.age` is the authority for repo -> key.

Current `epinephrine` projects and their deploy keys:

| Project       | Repository                                        | Deploy key                       |
| ------------- | ------------------------------------------------- | -------------------------------- |
| `nix`         | `git@github.com:ndrwstn/dotnix.git`               | `epinephrine-github-nix`         |
| `opencode`    | `git@gitea.impetuo.us:austin/opencode-config.git` | `epinephrine-gitea-opencode`     |
| `impetuous`   | `git@github.com:ndrwstn/khc-production.git`       | `epinephrine-github-impetuous`   |
| `nixautopkgs` | `git@github.com:ndrwstn/nixautopkgs.git`          | `epinephrine-github-nixautopkgs` |

Private repositories are cloned with read-write deploy keys named
`<host>-<site>-<repo>` (for example `epinephrine-github-nix`). Each key is
added only to the repository it serves and only installed on the sandbox hosts
that need it. `sandbox/private/secrets.jsonc` holds the private keys locally;
`sandbox/secrets.age` is the committed encrypted copy.

Recursive submodules use their own deploy keys:

- `opencode`:
  - `.opencode/skills/model-review` → `epinephrine-gitea-opencode-skill-model-review`
  - `extras/skills/day-recap` → `epinephrine-gitea-opencode-skill-day-recap`
  - `extras/skills/ha-dashboard-lookup` → `epinephrine-gitea-opencode-skill-ha-dashboard-lookup`
  - `extras/skills/ha-entity-lookup` → `epinephrine-gitea-opencode-skill-ha-entity-lookup`
  - `skills/upgrade-k8s` → `epinephrine-gitea-opencode-skill-upgrade-k8s`
- `impetuous`:
  - `.opencode/skills/upgrade-k8s` → `epinephrine-gitea-opencode-skill-upgrade-k8s`

## Provisioning

Build the template with:

```bash
./bin/build-sandbox-image
```

That decrypts `sandbox/template-identity.age` to inject the template identity
and builds the image. The image contains the hostname -> projects registry from
`sandbox/hosts.nix`, the identity at `/etc/age/identity.key`, and the encrypted
`sandbox/secrets.age` at `/etc/sandbox/secrets.age`.

CloudInit sets the hostname from the Proxmox VM name. On first boot
`sandbox-projects` reads `/proc/sys/kernel/hostname`, decrypts the secret, and
installs only that host's keys under `/home/austin/.ssh` (generic names). It
also writes `/run/sandbox/git-ssh-map` (repo -> key) for the `git-ssh`
wrapper, then creates each project as a bare repo plus one worktree per default
branch that exists upstream, running `git submodule update --init --recursive`
for each. There is no controller step.

`git clone --bare` records no fetch refspec, so the service installs
`remote.origin.fetch` itself, refreshes `origin/*` on every boot, and points
each provisioned branch at its `origin/<branch>` upstream. Fetching only moves
remote-tracking refs; local branches and worktrees are never moved.

## Project layout and worktrees

```text
/projects/<project>/
  repo.git/          # bare repo: objects, refs, config, modules
  master/            # worktree for master (if upstream has it)
  dev/               # worktree for dev (if upstream has it)
```

Key selection is automatic: the user's global `core.sshCommand` and each bare
repo point at the internal `git-ssh` dispatcher. It resolves the key from
`/run/sandbox/git-ssh-map`, which is generated from the decrypted secret, so
parent repos and submodules can live on any host or organization.

Create and remove worktrees with plain git:

```bash
git -C /projects/opencode/repo.git worktree add /projects/opencode/feat-x -b feat-x origin/dev
git -C /projects/opencode/feat-x submodule update --init --recursive
git -C /projects/opencode/repo.git worktree list
git -C /projects/opencode/repo.git worktree remove --force /projects/opencode/feat-x
```

Starting a worktree from `origin/dev` tracks the upstream branch automatically.
Starting one from the local `dev` branch does not; set it with
`git push -u origin feat-x` (or `git branch --set-upstream-to=origin/feat-x`
once the remote branch exists). A worktree containing submodules needs
`--force` to remove; git refuses otherwise. The service fetches
remote-tracking refs but never pulls, resets, or removes an existing worktree.

Create a clone with:

```bash
qm clone 9001 <vmid> --name <host> --full 1
qm set <vmid> --net0 virtio=<mac>,bridge=vmbr0,firewall=1,tag=50
qm start <vmid>
```

The sandbox provisions itself. The service refreshes remote-tracking refs but
never pulls, resets, or overwrites an existing working tree, so a reboot cannot
destroy agent changes.

The template identity is shared by every clone of the template, so a root
sandbox can decrypt all hosts' entries. Use per-host templates if you need
strict cryptographic isolation.

## OpenCode config

The normal OpenCode config is not a `/projects` project by default. On a host
without an editable checkout, `opencode-config` clones it into
`~/.config/opencode/repo` (read-only key) and links `opencode.json`,
`AGENTS.md`, `cli.json`, `agents/`, `skills/`, and `themes/` at the config
root. Update it with:

```bash
git -C ~/.config/opencode/repo pull
```

If `/projects/opencode/master` exists (an editable `opencode` project entry in
`sandbox/hosts.nix`), the links point at that worktree instead, and that host's
key can be read-write.

## DHCP and DNS

Keep DHCP as the address source, with reservations keyed by the MAC in the
inventory. The intended IP is also recorded for the local-horizon DNS record:

```text
<name>.impetuo.us -> <intended-ip>
```

Set the clone's MAC before its first boot:

```bash
qm set <vmid> --net0 virtio=<mac>,bridge=vmbr0,firewall=1,tag=50
```

If the reservation is wrong, DHCP still gives the VM an address; verify the
actual lease and correct the reservation/DNS before relying on the name.

## Client keys

The sandbox template authorizes the Monaco machine key and the iOS device keys
`bradley`, `halsey`, and `nimitz`. Add Linux client keys to the template when
Rex for Linux is available.

## Password reference

`opencode_password_ref` names the entry in the encrypted secrets file. The
OpenCode HTTP server uses Basic Auth, not SSH keys. Keep the actual password in
`sandbox/private/secrets.jsonc` and commit only `sandbox/secrets.age`.

The password reference is not wired yet. Until it is, each clone keeps the
managed OpenCode password in
`/persist/home/austin/.local/state/opencode/service.json`, so it survives
reboots of that clone but is not shared across clones.

## OpenCode client setup

OpenCode Desktop and the TUI do not support a flake-managed default remote
server. This is a manual, non-flake setup step.

Desktop: add a server at `http://<name>.impetuo.us:4096`, username `opencode`,
with the clone's password. Use the HTTP server route rather than Add SSH
server, which may install and start its own OpenCode CLI and service.

TUI: connect explicitly:

```bash
opencode --server http://<name>.impetuo.us:4096
```

`opencode.json`'s `server` field is ignored in v2, and the `OPENCODE_HOST` /
`OPENCODE_SERVER` environment variables do not redirect the v2 CLI. Only
`--server` selects a remote server.

Rex is separate: the flake declares `epinephrine` as a Rex host, and
`rex -S epinephrine ...` controls the Rex server on the sandbox.
