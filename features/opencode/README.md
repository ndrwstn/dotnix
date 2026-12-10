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

- `opencode-serve` listens on `127.0.0.1:4096`. It is not exposed on the VM's
  network.
- `rex` listens on a Unix socket and is reached over SSH.

The OpenCode server's service-managed Basic Auth credentials live in Austin's
OpenCode configuration. Print the pairing QR code with:

```bash
opencode-pair
```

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

If you want to attach from the Mac directly instead, use the pairing flow or
forward the loopback port over SSH/Rex's Forward Port action. Do not open
`4096` on the VM's network.

## Remote access (LAN only)

Rex does not have its own password. It authenticates through SSH, so the
sandbox uses Austin's personal `austin@impetuo.us` key from cloud-init. On the
Mac, `users/austin/ssh.nix` selects that key for `10.1.50.*` and
`opencode-sandbox*` hosts through the rbw agent. Apply the Home Manager change
before expecting `rex -S ssh://austin@<sandbox>` to work without a temporary
SSH config block.

The OpenCode server stays on `127.0.0.1:4096`. The intended path is to open a
Rex session on the sandbox and run `opencode-sandbox` there. For a direct client
on the Mac, keep the server on loopback and forward the port over SSH or use
Rex's Forward Port action:

```bash
ssh -L 4096:127.0.0.1:4096 austin@<sandbox>
```

OpenCode v2 manages its own Basic Auth password. `opencode-pair` prints the
pairing link/QR code; the TUI inside the sandbox discovers the service
automatically and does not need the password typed manually. Do not bind the
server to `0.0.0.0` or open `4096` on the VLAN unless you deliberately want
other LAN hosts to be able to execute code on the sandbox.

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
