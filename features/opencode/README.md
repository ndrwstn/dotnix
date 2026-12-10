# OpenCode v2 Proxmox sandbox template

The `opencode` machine is a reusable x86_64 NixOS template for an interactive
OpenCode development sandbox. It runs both the OpenCode v2 server and a
personal Rex server as `austin`. Proxmox clones receive their hostname and SSH
key through cloud-init and do not need individual flake machine entries.

The VM is intentionally permissive: `austin` has passwordless sudo. The VM
boundary, the Proxmox template, and restore are the security controls; the
sandbox is not trying to provide in-VM least privilege.

## Storage model

The image-builder disk is sized from the closure and is labeled `nixos`, then
mounted at `/nix` and `/boot`. Runtime root is a tmpfs, so unpersisted changes
disappear on every boot. Before making the VM a Proxmox template, attach and
format two additional disks:

```bash
mkfs.ext4 -L persist /dev/<persist-disk>
mkfs.ext4 -L projects /dev/<projects-disk>
```

The disks must be attached to the template so every clone receives its own
copy. They provide:

- `/persist` — machine identity, SSH keys, OpenCode configuration, sessions,
  service credentials, Rex state, and provider state.
- `/projects` — Git repositories and working trees.

The template contains no project data or reusable Git private keys.

## Build and import

Build the image on an x86_64 Linux builder:

```bash
nix build .#nixosConfigurations.opencode.config.system.build.cloudImage
```

Import the resulting raw image into Proxmox, attach and format the two durable
disks, configure the trusted LAN bridge/VLAN, and convert the VM to a template.
This is the one-time template setup. Clone the template for the default server
or for a stronger per-task isolation boundary.

Configure cloud-init on each clone with a unique hostname and Austin's SSH
public key, then start it. On the Proxmox host, for example:

```bash
qm set <vmid> --ciuser austin --sshkey <mac-public-key.pub>
qm set <vmid> --ipconfig0 ip=dhcp
qm set <vmid> --name opencode-<name>
```

`ciuser` must be `austin`, which is the account allowed by sshd. Both services
run as `austin`:

- `opencode-serve` listens on `0.0.0.0:4096`; the NixOS firewall allows port
  `4096` only from `10.0.0.0/8`.
- `rex` listens on a Unix socket and is reached over SSH; SSH is also limited
  to `10.0.0.0/8`.
- The template authorizes the Monaco machine key and the iOS device keys
  `bradley`, `halsey`, and `nimitz`. Add Linux client keys when Rex for Linux
  is available.

The OpenCode server's service-managed Basic Auth credentials live in Austin's
OpenCode configuration. Print a pairing link/QR for the LAN address with:

```bash
opencode-pair --url http://<vm-ip>:4096
```

Direct clients on the LAN can then use:

```bash
opencode --server http://<vm-ip>:4096
```

The service password is managed by OpenCode v2; the pairing link carries the
authentication. If you want a fixed password for a clone, run
`opencode service set password` as `austin`; the template itself does not bake
in a shared password. The non-secret inventory records
`opencode_password_ref`; actual passwords belong in
`sandbox/private/secrets.jsonc` and `sandbox/secrets.age`.

## Connecting

Add the clone as a Rex remote host on the Mac:

```sh
rex -S ssh://austin@<clone-host> ls
```

Then open a Rex session and start the OpenCode TUI:

```bash
opencode-sandbox
```

`opencode-sandbox` is a small wrapper around `opencode`. OpenCode v2 discovers
the managed background service through
`~/.local/state/opencode/service.json`; there is no `opencode attach` command
in v2. To point a client at the server explicitly, use:

```bash
opencode --server http://127.0.0.1:4096
```

If you want to attach from the Mac directly instead, point it at the VM's LAN
address and use the pairing flow:

```bash
opencode --server http://<vm-ip>:4096
```

## Remote access (LAN only)

Rex does not have its own password. It authenticates through SSH. The template
authorizes the Monaco machine key and the iOS device keys; the Mac selects the
Monaco key for `10.1.50.*` and for explicitly listed sandbox names in
`users/austin/ssh.nix`. Add future sandbox names to `sandbox/inventory.jsonc`
and the SSH host list. `opencode-sandbox` is only the template name and is not
an SSH host pattern.

The OpenCode server is a LAN service on `0.0.0.0:4096`; the NixOS firewall
allows it only from `10.0.0.0/8`. OpenCode v2 manages its own Basic Auth
password. `opencode-pair --url http://<vm-ip>:4096` prints a pairing link/QR
for the LAN address, and direct clients use that link or
`opencode --server http://<vm-ip>:4096`. The TUI inside the sandbox discovers
the local service automatically.

There is one trust boundary, `default`, for now. Split into per-boundary VMs
and secrets when the boundaries are defined.

No Tailscale or OpenTunnel is required for this LAN-only setup.

## Sudo and login

`security.sudo.wheelNeedsPassword = false` gives `austin` passwordless sudo.
The account has no password hash; SSH uses keys only, and the Proxmox console
autologins as `austin` for recovery. Use `sudo -i` inside the sandbox when the
agent needs root.

The vault is disposable. Any secret present in the VM is readable by the
agent, so keep Git/provider credentials scoped and rotate them after risky
runs. Use the Proxmox console and the pristine template as the break-glass and
recovery path.

## Updates and recovery

The template boots the NixOS generation built into the image. It does not fetch
or rebuild the flake at boot. Update a running clone deliberately from the
controller:

```bash
nixos-rebuild switch --flake .#opencode --target-host austin@<clone-host>
```

The NixOS generation remains available across reboots because `/nix` and
`/boot` are durable. A reboot clears the tmpfs root but preserves `/persist`
and `/projects`.

For routine updates, rebuild the template and create a fresh clone:

```bash
nix flake update
nix build .#nixosConfigurations.opencode.config.system.build.cloudImage
```

For project damage, reset or delete the Git working tree and reclone it from
the remote. For complete recovery, stop and delete the clone, then create a
new clone from the pristine Proxmox template.
