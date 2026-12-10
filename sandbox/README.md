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
