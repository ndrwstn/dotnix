# Nix Flake

NixOS and nix-darwin configurations using agenix for secret management.

## Setup

### NixOS

```bash
# Clone the development branch
git clone --branch dev https://github.com/ndrwstn/dotnix
cd dotnix

# Create machine configuration (if new machine)
mkdir -p machines/<hostname>
# Create metadata.nix for the machine (system, role, cacheProfile, features,
# users, windowManagers, access), plus configuration.nix. Add secrets.nix
# and/or hardware-configuration.nix when the machine needs them.
# Metadata and machine directories use lowercase names; the OS hostname is
# configured separately.
# Edit configuration.nix as needed

# Build and switch
nixos-rebuild switch --flake .#<hostname>
# Hostname is automatically set from flake after first build
```

### Darwin (macOS)

#### Quick Start

```bash
# 1. Install Homebrew (required for nix-darwin configuration)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# 2. Install standard Nix
sh <(curl -L https://nixos.org/nix/install) --daemon

# 3. Set hostname
sudo scutil --set ComputerName <hostname>
sudo scutil --set LocalHostName <hostname>
sudo scutil --set HostName <hostname>

# 4. Bootstrap nix-darwin from the dev branch (requires sudo for system.defaults)
sudo nix --extra-experimental-features "nix-command flakes" run nix-darwin -- switch --flake github:ndrwstn/dotnix/dev#<hostname>
```

**⚠️ Important:**

- Do NOT use Determinate Nix installer
- Your macOS username must be `austin` or `jessica` (or create a new user config)
- See **[DARWIN.md](DARWIN.md)** for detailed installation instructions and troubleshooting

#### Updates

```bash
# After initial setup (use sudo for system.defaults)
sudo darwin-rebuild switch --flake ~/.config/nix#<hostname>
```

## Supported Machines

<!-- BEGIN MACHINE INVENTORY -->

| Machine | System | Role | Features |
| --- | --- | --- | --- |
| `aldosterone` | `x86_64-linux` | `virtual` | opencode, impermanence, sandbox-projects |
| `epinephrine` | `x86_64-linux` | `virtual` | opencode, impermanence, sandbox-projects |
| `molybdenum` | `x86_64-linux` | `laptop` | cachix-push |
| `monaco` | `aarch64-darwin` | `desktop` | llm, clamav, remote-builder |
| `naphthalene` | `x86_64-linux` | `virtual` | cachix-push |
| `opencode` | `x86_64-linux` | `virtual` | impermanence |
| `plutonium` | `x86_64-darwin` | `laptop` | — |
| `siberia` | `x86_64-linux` | `desktop` | remote-builder, cachix-push, airplay |
| `silver` | `x86_64-linux` | `laptop` | remote-builder, cachix-push |
| `testosterone` | `x86_64-linux` | `virtual` | opencode, impermanence, sandbox-projects |
| `vasopressin` | `x86_64-linux` | `virtual` | opencode, impermanence, sandbox-projects |

<!-- END MACHINE INVENTORY -->

## Secret Management

This repository separates runtime secrets from interactive credentials:

- **agenix** manages platform/runtime secrets stored as encrypted `.age`
  files. Secrets are encrypted to the SSH public keys declared in
  `secrets/secrets.nix` (user and host keys) and decrypted at activation into
  `/run/agenix/...` for services and user configuration.
- **rbw** (Bitwarden CLI) manages interactive personal SSH keys and the local
  SSH agent. It is separate from agenix and is not used to decrypt system
  secrets.

### Adding Secrets

```bash
# Install agenix
nix-shell -p agenix

# Edit secrets (agenix automatically handles encryption/decryption)
agenix -e <secret-name>

# Secrets are defined in secrets/secrets.nix with their SSH recipients
```

### SSH Host Keys

agenix uses the declared SSH public keys, including host keys from
`/etc/ssh/ssh_host_*`, for encryption/decryption. Host keys are generated when
SSH is enabled on the system.
