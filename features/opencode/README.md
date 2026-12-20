# OpenCode v2 sandbox template

The `opencode` machine is a generic x86_64 NixOS configuration for an
interactive OpenCode development sandbox. The `epinephrine` and `aldosterone`
configurations import it and add their own age secrets; the `testosterone` and
`vasopressin` configurations are test sandboxes using the same model.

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

# Test sandbox configurations
nix build .#nixosConfigurations.testosterone.config.system.build.toplevel
nix build .#nixosConfigurations.vasopressin.config.system.build.toplevel
```

Per-sandbox configurations:

- import the generic `opencode` configuration;
- declare `age.secrets."opencode-sandbox"` using the normal agenix module;
- use `/persist/etc/ssh/ssh_host_ed25519_key` as the agenix identity path;
- enable sandbox project provisioning from the decrypted secret path;
- set the `git-ssh` override only on configurations that install the
  sandbox wrapper;
- expose the one-time `opencode-provision` unit for setting the service
  password during provisioning.

Each sandbox age bundle is encrypted to Austin and that sandbox's host key.

The generic template disables NixOS SSH host-key generation. Cloud-init stages
the per-clone host key on tmpfs at `/run/sandbox-bootstrap/ssh_host_ed25519_key`;
the `sandbox-ssh-host-key` unit is required before `sshd`, runs after
`cloud-init.service`, and conditionally persists it to
`/persist/etc/ssh/ssh_host_ed25519_key` (validates the protected copy it
publishes, atomically publishes no-clobber, cleans abandoned installer scratch
on startup, accepts an existing matching key, and fails closed without overwrite
on mismatch or missing input). The host key
must already exist at `/persist/etc/ssh/ssh_host_ed25519_key` before the first
activation of a per-host generation, because agenix activation runs before
cloud-init on boot: fresh clones boot the generic template, finish cloud-init,
and then switch to the matching per-sandbox configuration. Authorized client SSH
keys are managed by the flake. The sandbox bootstrap and Proxmox control-plane
steps are private operator responsibilities, not part of this repository.

Cloud-init is persistent per-clone configuration rather than a one-time seed.
Each sandbox's versioned vendor snippet lives in Proxmox snippet storage under
the flat filename `nix-opencode-sandbox-<host>-<UTC YYYYMMDDHHMMSS>.yaml`
(Proxmox does not allow nested directories in snippet volume IDs) and remains
attached through `cicustom` for the VM's lifetime. On every boot cloud-init
replays the same key to tmpfs; `sandbox-ssh-host-key` accepts it only when it
matches the persistent `/persist` key and deletes the tmpfs copy. There is no
seed-retirement phase or post-bootstrap seed rebuild. Upload a new timestamped
snippet only when its contents change (for example host-key rotation), update
the VM's `cicustom` reference and regenerate its cloud-init drive, verify the
resulting boot, then delete the previous version.

An old snippet that writes directly to `/persist` bypasses the
`sandbox-ssh-host-key` installer; replace any such seed with a staging-only
snippet before booting the revised generation. The private controller must
verify the staged host key matches the target's declared public recipient and
pin first SSH contact to that key with `StrictHostKeyChecking=yes` (no
`accept-new`, `ssh-keyscan`, or guest-agent discovery), so a wrong-sandbox key
stops before provisioning or activation. For existing `epinephrine` and
`aldosterone` guests, verify the persisted host key against the updated
recipient pin before switching; if it differs, stop and use an explicit rekey
or reprovision path rather than overwriting the persisted key.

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

The OpenCode Browse feature keeps the relay loopback-only by default; sandbox
agents run `browse mcp` on Monaco through a restricted SSH forced command. See
`../opencode-browse/README.md` for routing, pairing, and persistence details.

Direct clients on the LAN can use:

```bash
opencode --server http://<vm-ip>:4096
```

`opencode-provision` reads `passwords.opencode` from the decrypted sandbox
secret and runs `opencode service set password` once during provisioning. It
then restarts `opencode-serve.service` because changing the managed service
setting stops the server, and waits for the unit to be active and a bounded
localhost HTTP probe to succeed. A Nix switch
does not apply `passwords.opencode`: after a switch or a bundle password change,
the controller/operator must deliberately start `opencode-provision.service`
and perform the final authenticated access/pairing check. The resulting service
state persists under `/persist/home/austin/.local/state/opencode/service.json`.
The pinned OpenCode CLI takes the password as a command-line argument, so it is
briefly visible in process arguments to same-user processes in the guest while
that command runs; this is guest-runtime exposure only, not a Nix/Cachix path.
Passwords must be nonempty strings without NUL or control characters.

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
or rebuild the flake at boot, and there are no automatic Git sync timers. The
`opencode-config` boot service only links an existing local config checkout;
it performs no network Git synchronization, recursively deletes paths, or
replaces non-symlink files. Its readiness check only runs a local read-only
`git submodule status` against an existing checkout. `opencode-config-provision.service` is an explicit action that creates
a missing fallback config checkout atomically; it does not restart or activate
services. `sandbox-projects-enroll.service` is an explicit create-only action
that creates missing project repositories and worktrees (seeding origin
tracking refs on initial clone); rerunning it leaves existing checkouts
untouched and reports incomplete worktrees or stale `core.sshCommand`
overrides with explicit Git repair commands. Its status file starts as
`in-progress` and becomes `ok` only after the full batch succeeds; an
interrupted or failed run is not reported as success. Subsequent repository
updates are ordinary explicit Git CLI commands. Deploy keys are published as complete
generations under `~/.ssh/.sandbox-managed` and selected by one atomic runtime
map update; legacy top-level `~/.ssh` keys are removed only when their public
key matches a staged key, and mismatching legacy files are left untouched.
Removing a key from the bundle retires its map entry but is not revocation:
revoke it at the Git provider. The previous generation retains only key
filenames still present in the new bundle for in-flight SSH and is pruned on
the next successful install. Supported deploy-key repository URLs are
scp-like `[user@]host:path` / bracketed IPv6 SCP forms and
`ssh://[user@]host[:port]/path` with ports `1–65535`; percent-encoded URLs and
other schemes are rejected. Map lookups preserve user, host, port, and exact
path, including `.git` suffixes and absolute vs relative paths. Password
application is the deliberate `opencode-provision.service` bootstrap exception
described above.

The NixOS generation remains available across reboots because `/nix` and
`/boot` are durable; a reboot clears the tmpfs root but preserves `/persist`
and `/projects`. Per-sandbox updates and bootstrap operations are performed by
the operator/control plane using the private contract, not by scripts in this
repository.
