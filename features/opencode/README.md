# OpenCode v2 sandbox template

The `opencode` machine is a generic x86_64 NixOS configuration for an
interactive OpenCode development sandbox. The `epinephrine` and `aldosterone`
configurations import it and add their own age secrets.

The VM is intentionally permissive: `austin` has passwordless sudo. The VM
boundary and host/Proxmox isolation are the security controls; the sandbox is
not trying to provide in-VM least privilege.

## Storage model

The image-builder disk is labeled `nixos` and mounted at `/nix` and `/boot`.
Runtime root is a tmpfs, so unpersisted changes disappear on every boot. Two
additional durable filesystems provide:

- `/persist` — persistent state, including the cloud-init-provided SSH host
  key, OpenCode configuration/sessions, service state, and Rex state.
- `/projects` — Git repositories and working trees.

The generic template contains no project data, shared age identity, deploy
keys, or per-sandbox secrets.

## Flake outputs

```bash
# Generic template image
nix build .#nixosConfigurations.opencode.config.system.build.cloudImage

# Per-sandbox configurations (selected by hostname)
nix build .#nixosConfigurations.epinephrine.config.system.build.toplevel
nix build .#nixosConfigurations.aldosterone.config.system.build.toplevel
```

Per-sandbox configurations:

- import the generic `opencode` configuration;
- declare `age.secrets."opencode-sandbox"` using the normal agenix module;
- use `/persist/etc/ssh/ssh_host_ed25519_key` as the agenix identity path;
- enable sandbox project provisioning from the decrypted secret path;
- expose the one-time `opencode-provision` unit for setting the service
  password during provisioning.

The generic template disables NixOS SSH host-key generation. The per-clone host
key is supplied by cloud-init and persisted in `/persist` before sshd starts.
Authorized client SSH keys are managed by the flake. The sandbox bootstrap and
Proxmox control-plane steps are private operator responsibilities, not part of
this repository.

## Services

Both services run as `austin`:

- `opencode-serve` listens on `0.0.0.0:4096`; the NixOS firewall allows port
  `4096` only from `10.0.0.0/8`.
- `rex` listens on a Unix socket and is reached over SSH; SSH is also limited
  to `10.0.0.0/8`.

The OpenCode server uses Basic Auth. Print a pairing link/QR for the LAN
address with:

```bash
opencode-pair --url http://<vm-ip>:4096
```

Direct clients on the LAN can use:

```bash
opencode --server http://<vm-ip>:4096
```

`opencode-provision` reads `passwords.opencode` from the decrypted sandbox
secret and runs `opencode service set password` once during provisioning. The
resulting service state persists under
`/persist/home/austin/.local/state/opencode/service.json`.

## Connecting

OpenCode v2 discovers the managed background service through
`~/.local/state/opencode/service.json`; there is no `opencode attach` command in
v2. `opencode-sandbox` is a small wrapper around `opencode`.

Rex does not have its own password; it authenticates through SSH. Authorized
client keys and the SSH host list are flake-controlled in
`machines/opencode/configuration.nix` and `users/austin/ssh.nix`.
`opencode-sandbox` is only the template wrapper name and is not an SSH host
pattern.

The OpenCode server is a LAN service; the NixOS firewall allows it only from
`10.0.0.0/8`. OpenCode v2 manages its own Basic Auth password and
`opencode-pair --url http://<vm-ip>:4096` prints a pairing link/QR for the LAN
address.

## Sudo and login

`security.sudo.wheelNeedsPassword = false` gives `austin` passwordless sudo.
The account has no password hash; SSH uses keys only, and the console
autologins as `austin` for recovery.

The vault is disposable. Any secret present in the VM is readable by the
agent, so keep Git/provider credentials scoped and rotate them after risky
runs.

## Updates and recovery

The template boots the NixOS generation built into the image. It does not fetch
or rebuild the flake at boot. The NixOS generation remains available across
reboots because `/nix` and `/boot` are durable; a reboot clears the tmpfs root
but preserves `/persist` and `/projects`. Per-sandbox updates and bootstrap
operations are performed by the operator/control plane using the private
contract, not by scripts in this repository.
