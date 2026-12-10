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

`projects` is optional and may remain empty until project ownership is decided.
It currently records the projects cloned into `epinephrine`; the flake does not
yet consume it for first-boot provisioning.

Current `epinephrine` projects:

- `nix` — `https://github.com/ndrwstn/dotnix.git`
- `opencode` — `git@gitea.impetuo.us:austin/opencode-config.git`
- `impetuous` — `git@github.com:ndrwstn/khc-production.git`

The clone used the existing Gitea and GitHub keys, installed as
`/home/austin/.ssh/id_gitea` and `/home/austin/.ssh/id_github`. These are not
in the repository; the flake-managed secret/provisioning path is still to be
implemented.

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
