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

`projects` records the projects that belong in each sandbox. The same manifest
is baked into the template image (see `machines/opencode/configuration.nix`);
the inventory stays the human-readable record and is not parsed at runtime.

Current `epinephrine` projects and their deploy keys:

| Project     | Repository                                        | Deploy key                     |
| ----------- | ------------------------------------------------- | ------------------------------ |
| `nix`       | `git@github.com:ndrwstn/dotnix.git`               | `epinephrine-github-nix`       |
| `opencode`  | `git@gitea.impetuo.us:austin/opencode-config.git` | `epinephrine-gitea-opencode`   |
| `impetuous` | `git@github.com:ndrwstn/khc-production.git`       | `epinephrine-github-impetuous` |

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

On a sandbox the keys live in `/home/austin/.ssh/` (persisted). The template
image contains the project manifest but no key material. Deliver a host's keys
and trigger provisioning with:

```bash
sandbox/provision.sh epinephrine austin@epinephrine.impetuo.us
```

That decrypts `sandbox/secrets.age` locally, streams only that host's keys over
SSH under their generic names (`github-nix`, `gitea-opencode`, ...), and runs
`systemctl restart sandbox-projects`. The service clones any project whose
working tree is missing and never pulls, resets, or overwrites an existing one,
so a reboot cannot destroy agent changes. Re-run the script after adding a
project or rotating a key.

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
