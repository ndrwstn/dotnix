# Vaultwarden migration — 1Password unwiring log

**Status:** 1Password integrations are unwired; rbw is wired; pending rbw login/pre-flight and a switch.
**Branch:** `feat/vaultwarden`
**Date:** 2026-12-04 — revised after a repo-history audit
**Scope:** Nix configuration only. Kubernetes, External Secrets, and 1Password Connect are untouched.

This file exists to make the implicit explicit. 1Password did more than provide a
GUI; it supplied an SSH agent, a CLI session, shell environment injection, an
autostart unit, polkit rules, a browser allowlist, and a set of files that existed
only to let OpenSSH talk to that agent. When those are removed, the failure is
usually not "1Password is gone" but something indirect: `Permission denied
(publickey)`, an unset environment variable, or a browser extension that cannot
connect. This log maps each piece to what breaks and what replaces it.

## Scope and rules

- 1Password remains installed as a **GUI only**, for copy/paste during the
  transition. There is no CLI, agent, autostart, polkit, or browser integration
  in the target state.
- The Kubernetes cluster keeps 1Password Connect and every `ExternalSecret` until
  a separate migration. Nothing in `kubernetes/` is in scope here.
- The inventory was captured with `op vault list` and `op item list` only.
  **No passwords were viewed, read, or exported.** No `op item get`, `op read`,
  `op inject`, `op document get`, or `op export` was used.
- Inventory files are in the primary checkout at `tmp/1password/` (gitignored):
  `vaults.json`, `items.json`, `ssh-keys.json`, `api-credentials.json`.
  They contain metadata only (title, ID, vault, category, timestamps).

## Final implementation (2026-12-04)

Scope is 1Password only. **Agenix is not being replaced or rewired**: no
`secrets/` changes, no `age.secrets`, no file-key deployment. External projects
are not modified; external `op` consumers are ignored, including `KOBO`.

- **SSH agent/CLI replacement:** `rbw` 1.15.0 from the pinned nixpkgs, plus
  `pinentry-tty` (terminal prompt for the full master password; no PIN,
  biometric, keychain, or remembered unlock). Revisit `pinentry-gnome3` /
  `pinentry_mac` / `pinentry-curses` later if the terminal prompt is awkward.
- **Agent lifecycle:** no systemd/launchd auto-start. `rbw unlock` in a terminal
  starts `rbw-agent`; `rbw lock` forces the master again. `lock_timeout` is 8h.
- **Socket:** `~/.ssh/rbw-agent.sock` is a stable symlink to rbw's socket
  (`$XDG_RUNTIME_DIR/rbw/ssh-agent-socket` on Linux,
  `$(getconf DARWIN_USER_TEMP_DIR)/rbw-<uid>/ssh-agent-socket` on Darwin).
  `IdentityAgent` uses the stable symlink only for local sessions, so `rex`
  cannot override `ssh` via `SSH_AUTH_SOCK`.
- **1Password:** GUI only. The CLI, NixOS module, overlay, macOS cask, shell
  template, autostart, polkit, browser allowlist, Safari masApp, and the `^op`
  filter are removed.
- **Pre-flight:** `rbw list --field=type` must show the SSH key items. If the
  `bw` import stored them as notes, stop and fix the import. Remove the
  `- COMPROMISED` duplicates first.

## What uses `op://` vs. the agent

- **`op://` appears only in the template** in `users/austin/1password.nix`:
  three commented `export` lines (BrightData, Exa.ai, Obsidian MCP). No other
  file _inside this repo_ uses an `op://` URI.
- **Inside this repo, `op` is invoked only there**, via `op signin` and
  `op inject` in the shell init. Four `direnv` files elsewhere do call it; see
  `op` consumers outside this repo.
- **SSH does not use `op://`.** It uses the 1Password SSH agent configured in
  `users/austin/ssh.nix` (`IdentityAgent`, fingerprint `.pub` matching) plus the
  `SSH_AUTH_SOCK` exports. The agent signs; the CLI is not involved.
- **The remote builder is independent.** `features/remote-builder/default.nix`
  sets `IdentityAgent none` and uses `key-nixbuilder.age`; it will not break when
  the 1P agent is removed.
- **`1Password for Safari`** is a separate macOS App Store app in
  `homebrew.masApps`, not an `op://` consumer. It is a browser integration and
  must be removed manually (`masApps` entries do not uninstall apps).
- **`op` also serves work outside this repo.** Four `direnv` files call
  `op read` / `op item get`; see `op` consumers outside this repo below. That is
  what keeps the binary alive after the agent is gone.

## The agenix SSH keys are inventory, not wiring

> **Not in scope.** Agenix is unchanged. This section is historical context
> from the audit; no file-key rewire is planned or implemented.

The `.age` files in `secrets/ssh/` do not feed SSH today. They were added as
infrastructure and never connected:

- `machine-*.age` and `key-{gitea,github}.age` were added starting in `561044e`
  (2025-09-25) with recipients in `secrets/secrets.nix`. No Nix file on any
  branch has ever referenced them: `git log --all -S` over `*.nix` finds only
  the commit that added the blobs, and no `age.secrets` consumer exists for any
  of them.
- What did supply file keys before was a single shared key, `ssh-setup.age`,
  symlinked to `~/.ssh/setup` by `home.activation.linkSetupKey` and gated on a
  `setup-key` capability. It was removed in `1e2c6db` (2026-07-23, "rotate
  compromised keys and remove ssh-setup"). The dangling `~/.ssh/ssh-setup`
  symlink is the residue.
- The agent integration predates all of this (`01f2fc2`); `721994e` (2025-09-27)
  added the `SHA256_*.pub` placeholders that let it match host-specific keys.
  SSH has worked through the agent since, not through any decrypted secret.

Three supporting facts:

- **Decryption is independent of 1Password.** `systems/common/secrets.nix` sets
  `age.identityPaths = [ "/etc/ssh/ssh_host_ed25519_key" ]`. `/run/agenix`
  currently holds `atuin`, `general`, `syncthing*`, and `nixbuilder-client`, so
  adding `age.secrets` entries needs no user key and no agent.
- **The consumer pattern already exists in this repo.** `machines/_opencode/secrets.nix`
  (`704eb76`) wired a key straight to a path:
  `age.secrets.key-gitea = { file = …; path = "/home/austin/.ssh/id_gitea"; mode = "0600"; owner = "austin"; }`.
  This is historical context only; no rewire uses it.
- **Payloads are current; the plaintext copies are not.** The `.age` payloads are
  current (confirmed 2026-12-04) and every running host is reachable from monaco
  today. The gitignored `secrets/ssh/*.json` files are stale working copies:
  `monaco`, `silver`, and `siberia` match the fingerprint map in
  `users/austin/ssh.nix`, while `plutonium`, `molybdenum`, `svalbard`, and
  `naphthalene` do not. Do not use the JSON as the source of truth, and do not
  assume a mismatched `.json` means a stale `.age`.

## `op` consumers outside this repo

> **Out of scope.** No external project is modified. Removing `op` may break
> these `.envrc` files; that is accepted.

The CLI is not only used by the shell template. Four `direnv` files call it, and
they outlive any Nix change:

| File                              | Call                                                    | Vault      | Notes                     |
| --------------------------------- | ------------------------------------------------------- | ---------- | ------------------------- |
| `KOBO/.envrc`                     | `op read 'op://Kubernetes/6dngl…/external_{user,pass}'` | Kubernetes | real; production DB creds |
| `~/Temporary/…KOBOBACKUP/.envrc`  | same items                                              | Kubernetes | duplicate copy            |
| `~/Temporary/…NVR/.envrc`         | `op item get twzx… --reveal`                            | unknown    | probably disposable       |
| `~/Temporary/…BROWSERTEST/.envrc` | `op item get zma4… --reveal`                            | unknown    | probably disposable       |

The `op` binary is removed from this repo. External consumers are not updated;
any breakage is accepted and out of scope.

## Legend

| Status     | Meaning                                                      |
| ---------- | ------------------------------------------------------------ |
| `pending`  | Present today; will be removed when the unwire commit lands. |
| `rewire`   | Replacement identified; not yet wired.                       |
| `done`     | Replacement in place.                                        |
| `keep`     | Intentionally retained during the transition (GUI only).     |
| `deferred` | Out of scope for the first unwire; revisit later.            |
| `blocked`  | Replacement exists, but is gated on work outside this repo.  |
| `unknown`  | Needs a decision or verification before removal.             |

## Inventory snapshot

### Vaults

| Vault      | Items |
| ---------- | ----: |
| Private    |   867 |
| McKean     |   103 |
| Kubernetes |    51 |
| Network    |    19 |
| Shared     |     0 |

The human scope for a Vaultwarden trial is Private + McKean + Network (989
items). Kubernetes is cluster-only and stays in 1Password for now.

### Categories

| Category               | Items |
| ---------------------- | ----: |
| LOGIN                  |   706 |
| PASSWORD               |   268 |
| SSH_KEY                |    19 |
| DOCUMENT               |    13 |
| SECURE_NOTE            |    12 |
| WIRELESS_ROUTER        |     6 |
| CREDIT_CARD            |     3 |
| IDENTITY               |     3 |
| SOFTWARE_LICENSE       |     3 |
| API_CREDENTIAL         |     2 |
| BANK_ACCOUNT           |     1 |
| MEMBERSHIP             |     2 |
| REWARD_PROGRAM         |     1 |
| SOCIAL_SECURITY_NUMBER |     1 |

### SSH key items (19)

All are in the `Private` vault. `SHA256` values are from the fingerprint map in
`users/austin/ssh.nix`; the item title is what the 1Password UI shows.

| Item title                                  | ID                           | Role / notes                                |
| ------------------------------------------- | ---------------------------- | ------------------------------------------- |
| `monaco`                                    | `vd5w2zmu74j3h45ehzjufbk6le` | Host key, `SHA256:Negs/…`                   |
| `silver`                                    | `xysf3mkqymcuedvi3dvrwerh6i` | Host key, `SHA256:wLzl…`                    |
| `plutonium`                                 | `vv5gcb3fbsgeurjf6jienlqcli` | Host key, `SHA256:hXkM…`                    |
| `molybdenum`                                | `xkcb2gw3t5llcdvcfpctyg2agy` | Host key, `SHA256:kmWu…`                    |
| `siberia`                                   | `sm33w5gdolmlbcgjtw3355udka` | Host key, `SHA256:FG87…`                    |
| `bradley`                                   | `v5dm7fb7xvm4222zx33nigir7i` | iOS device key                              |
| `halsey`                                    | `5q34uwuezkiujeqfuxhaf2dpja` | iOS device key                              |
| `nimitz`                                    | `r4xkpon7vualfcgbcdq3g5tf34` | iOS device key                              |
| `mckinley`                                  | `ipc6zrw42zs2no2xn6whgivkwm` | Windows device key                          |
| `gitea : austin@impetuo.us`                 | `ofkq57s6pf27ttoodwcbyr2coa` | Service key, `SHA256:TouY…`                 |
| `github : abaustin@gmail.com`               | `pkd4ehz6ikvltaivtp6apbxht4` | Service key, `SHA256:MPuS…`                 |
| `nix-remote`                                | `5uq62gngt6nbd6l4sif5ltdcvy` | Already agenix `key-nixbuilder`             |
| `gitea : mckean.impetuo.us`                 | `dmrcbdehdov62fivmshegh7a5u` | Service key, not in `ssh.nix` maps          |
| `monaco : mckean.impetuo.us`                | `pvhasdzgec2qb37tguuybkazvm` | Service key, not in `ssh.nix` maps          |
| `nietzsche-monaco`                          | `dyxmi4kbymeryynogsg32vos7q` | `SHA256:Nfbm…`; no agenix secret today      |
| `austin@impetuo.us`                         | `2hfrenltzl2pureu4h6d2w5xuu` | Personal key; the agenix `austin` recipient |
| `austin@stirner`                            | `ihlpqfbxr4ajnnuusk4pamgei4` | Personal key; not in `ssh.nix` maps         |
| `gitea : austin@impetuo.us - COMPROMISED`   | `ofqmbpnkh5qtcsesmjbwx4nl6e` | Ignore; do not rewire                       |
| `github : abaustin@gmail.com - COMPROMISED` | `tbbuadxpd4ltihb4wndg57gbcy` | Ignore; do not rewire                       |

**Missing:** there is no `naphthalene` SSH item by host name, although
`users/austin/ssh.nix` has a fingerprint for it and the machine is in
`machines`. This does not block the unwire: `naphthalene` is a build target, not
a client, and its client access runs over `key-nixbuilder`. Its host key stays in
`ssh.nix` as RSA. See discrepancies #1.

### `op://` references in the shell template

These are in `users/austin/1password.nix` and are currently commented out. They
are `LOGIN` items, not `API_CREDENTIAL`, which is why they do not appear in the
API credential list.

| Reference                                         | Item title                        | ID                           |
| ------------------------------------------------- | --------------------------------- | ---------------------------- |
| `op://Private/mf2zkmjt6yw3eaoeemkgq7o4yy/API_KEY` | `Bright Data : austin@impetuo.us` | `mf2zkmjt6yw3eaoeemkgq7o4yy` |
| `op://Private/khtjwtdqcxlbj4bs7nuoqo36pa/API_KEY` | `Exa.ai : austin@impetuo.us`      | `khtjwtdqcxlbj4bs7nuoqo36pa` |
| `op://Private/fgykqgqohmb4hflgpfkdfotk5q/API_KEY` | `Obsdian MCP : Primary`           | `fgykqgqohmb4hflgpfkdfotk5q` |

### Cluster boundary

- `Kubernetes` vault: 51 items, all `LOGIN`/`PASSWORD`. Cluster-only; do not
  import during the human trial.
- `Network` vault contains `1Password (Connect) - khc` (`q674652tfh3vr6nd222y2eglw4`),
  cluster-adjacent. Leave it with 1Password.
- `Shared` vault is empty.

## Loss log

> The Status column below reflects the pre-unwire audit. The final state is in
> "Final implementation": 1P rows are removed, and the SSH/CLI rows are replaced
> by rbw.

| Capability                               | Wired at                                                                                                    | 1Password reference                          | What breaks                                                           | Symptom                                                                                          | Rewire                                                                    | Status            |
| ---------------------------------------- | ----------------------------------------------------------------------------------------------------------- | -------------------------------------------- | --------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------- | ----------------- |
| SSH agent: key offering + signing        | `users/austin/ssh.nix` (`IdentityAgent`, `Match host * exec "test -z $SSH_CONNECTION"`)                     | 17 usable SSH key items above                | No agent to answer `publickey` challenges                             | `Permission denied (publickey)` on every host                                                    | rbw SSH agent                                                             | pending           |
| Fingerprint-based key selection          | `users/austin/ssh.nix` (`formatFingerprintFilename`, `SHA256_*.pub`, `sshFilePermissions`)                  | Host/service key items by fingerprint        | The `.pub` placeholders have nothing to match                         | SSH never offers the right key                                                                   | Removed; rbw selects the key                                              | pending           |
| Agent forwarding                         | `users/austin/ssh.nix` (`ForwardAgent = "yes"` per internal host)                                           | n/a                                          | No forwarded agent for hops                                           | Second-hop SSH fails unless the target has its own key                                           | Machine keys are already in every `authorized_keys`; no forwarding needed | pending           |
| `SSH_AUTH_SOCK` exports                  | `users/austin/nixos/default.nix`, `users/austin/darwin/default.nix`, `systems/darwin/default.nix` (launchd) | n/a                                          | Socket unset                                                          | Same as SSH                                                                                      | rbw stable symlink; IdentityAgent local-only                              | pending           |
| `op` CLI                                 | `systems/nixos/1password.nix` (`programs._1password`), `overlays/1password-cli.nix`                         | n/a                                          | No `op` command                                                       | `command not found`; scripts using `op` stop                                                     | Removed; external consumers ignored                                       | done              |
| `op` setgid wrapper                      | `overlays/1password-cli.nix` (C launcher re-exec through `/run/wrappers/bin/op`)                            | n/a                                          | Ad hoc `op` cannot reach the desktop app                              | `op` fails to authenticate                                                                       | Removed with the CLI                                                      | done              |
| `op inject` shell environment            | `users/austin/1password.nix` (`op signin`, `op inject`, tmux propagation)                                   | Bright Data, Exa.ai, Obsdian MCP items above | No env injection on shell start                                       | `BRIGHTDATA_API_TOKEN`, `EXA_API_KEY`, `OBSIDIAN_API_KEY` unset (they are already commented out) | rbw get (dormant) or drop                                                 | pending           |
| `OP_SESSION_*` / tmux propagation        | `users/austin/1password.nix`                                                                                | n/a                                          | No cross-pane session reuse                                           | Irrelevant without `op`                                                                          | None                                                                      | pending           |
| GUI autostart                            | `users/austin/nixos/1password.nix` (systemd user unit `_1password`)                                         | n/a                                          | The app no longer starts at login                                     | 1Password not running until launched                                                             | Launch manually for copy/paste                                            | keep GUI          |
| Polkit / system auth                     | `systems/nixos/1password.nix` (`polkitPolicyOwners = [ "austin" ]`)                                         | n/a                                          | GUI falls back to account password                                    | Password prompt instead of system auth                                                           | None; Bitwarden later                                                     | pending           |
| Browser integration allowlist            | `systems/nixos/1password.nix` (`/etc/1password/custom_allowed_browsers`)                                    | n/a                                          | Browser extension cannot connect                                      | "1Password is not connected"                                                                     | Bitwarden extension later                                                 | pending           |
| `1Password for Safari` (macOS App Store) | `users/austin/darwin/homebrew.nix` (`masApps`)                                                              | n/a                                          | Safari extension remains installed; `masApps` does not uninstall apps | Extension stays and may try to connect                                                           | Manually remove the app/extension; Bitwarden Safari extension later       | pending (manual)  |
| macOS CLI cask                           | `users/austin/darwin/homebrew.nix` (`1password-cli`)                                                        | n/a                                          | No `op` on macOS                                                      | `command not found`                                                                              | Removed; external consumers ignored                                       | done              |
| `OP_PLUGIN_ALIASES_SOURCED`              | `users/austin/nixos/default.nix`                                                                            | n/a                                          | `op` plugin aliases gone                                              | Minor                                                                                            | None                                                                      | pending           |
| `P` keybind                              | `users/austin/nixos/hyprland/default.nix`, `users/austin/nixos/i3/default.nix`                              | n/a                                          | Key no longer opens the vault                                         | Key does nothing                                                                                 | Keep pointing at the 1P GUI, or Bitwarden later                           | keep (decision)   |
| Atuin history filter                     | `users/austin/atuin.nix` (`^op `)                                                                           | n/a                                          | Filter is obsolete                                                    | None                                                                                             | Replaced with `^rbw `                                                     | deferred          |
| GUI itself                               | `users/austin/darwin/homebrew.nix` cask; NixOS `_1password-gui` package                                     | n/a                                          | Nothing; this is the retained copy/paste path                         | n/a                                                                                              | Keep until Bitwarden is the daily driver                                  | keep              |
| Service keys (gitea, GitHub, nixbuilder) | `secrets/ssh/key-*.age`, `features/remote-builder`                                                          | `gitea : …`, `github : …`, `nix-remote`      | Git push/auth fails                                                   | `Permission denied (publickey)` for gitea/GitHub                                                 | rbw agent; agenix untouched                                               | pending           |
| iOS/Windows device keys                  | `users/austin/ssh.nix` `devices` map                                                                        | `bradley`, `halsey`, `nimitz`, `mckinley`    | Device SSH fails                                                      | Device cannot authenticate                                                                       | New keys per device, public halves added to `devices`                     | pending / unknown |

## Background magic: what 1Password was doing implicitly

### Shell start

`users/austin/1password.nix` runs on every interactive zsh start when not over
SSH and not already injected:

1. `eval "$(op signin)"` obtains an `OP_SESSION_<account>` token, using the
   desktop app integration when available. The token is propagated to tmux's
   session and global environments so new panes inherit it.
2. `source <(op inject -i "${templateDir}/${templateFile}")` resolves the
   template in memory. Nothing is written to disk.
3. `_ASTN_OP_INJECTED=1` prevents repeat work in the same shell.

The template contains only `op://` URIs; the comments say the search-provider
credentials are intentionally disabled. That is why removing this path currently
loses no active environment variables — but it also means the mechanism is easy
to forget when those keys are re-enabled.

### SSH

- `SSH_AUTH_SOCK` is set in three places: NixOS systemd user session variables,
  NixOS/darwin zsh init (only when `SSH_CONNECTION` is empty), and the macOS
  launchd GUI environment. A fourth actor also owns it: rex's per-session agent
  (`~/Library/Application Support/rex/agent/…`) wins in interactive shells, so
  `ssh-add -l` queries rex, not 1Password. `ssh` itself is unaffected because
  `IdentityAgent` is explicit; anything reading `SSH_AUTH_SOCK` directly is not.
- `IdentityAgent` is set only for local sessions via
  `Match host * exec "test -z $SSH_CONNECTION"`, so a login over SSH keeps
  `sshd`'s forwarded socket instead of the local 1Password socket.
- `IdentityFile` points at fingerprint-named `.pub` files, not private keys.
  `IdentitiesOnly yes` tells OpenSSH to offer only that key; the agent matches
  the public key to the private key stored in 1Password and signs.
- `ForwardAgent yes` on internal hosts lets a hop reuse the local agent.
- `sshFilePermissions` copies the `.pub` placeholders to real files and chmods
  them 600 because SSH checks `IdentityFile` permissions even for public text.

### GUI and browser

- `systems/nixos/1password.nix` enables `programs._1password` and
  `programs._1password-gui`, sets `polkitPolicyOwners = [ "austin" ]`, and writes
  `/etc/1password/custom_allowed_browsers` for `ungoogled-chromium` and `firefox`.
- `users/austin/nixos/1password.nix` starts `_1password-gui --silent` as a
  systemd user service bound to `graphical-session.target`.
- `OP_PLUGIN_ALIASES_SOURCED=1` lets 1Password's shell plugins report that their
  aliases are already sourced.

### CLI packaging

`overlays/1password-cli.nix` replaces the stock `op` with a small C launcher that
re-execs through `/run/wrappers/bin/op` to acquire the setgid group the NixOS
module creates, using `OP_NIX_WRAPPER_REEXEC` to avoid a loop. This is the piece
that makes `op` work with the desktop app on NixOS, so the module and the overlay
are retired together; external `op` consumers are out of scope.

## Not removed / out of scope

- Agenix: `secrets/`, `age.secrets`, `systems/common/secrets.nix`, machine and
  service keys are untouched and not part of this migration.
- External projects, including `KOBO` and the `~/Temporary` `.envrc` files: not
  modified. Removing `op` may break them; accepted.
- 1Password account `ndrwstn.1password.com` (`abaustin@gmail.com`), all vault
  data, the iOS app, and the GUI on macOS/NixOS.
- Kubernetes: `external-secrets`, the `onepassword` ClusterSecretStore, the
  Connect server, `onepassword.sops.yaml`, and all `ExternalSecret` resources.
- The `Kubernetes` vault (51 items) and the `1Password (Connect) - khc` item in
  `Network`.
- Passkeys and document contents were not part of this inventory. 1Password's
  desktop export does not carry passkeys; iOS 26 CXP is the transfer path when
  the human trial reaches that point.

## Discrepancies and open questions

1. **`naphthalene` has no `machine-naphthalene.age`.** The file was added in
   `f0af5d9` and later deleted, and `secrets/secrets.nix` defines a `naphthalene`
   recipient with no corresponding secret. It does not need a client key: it is a
   build target, and the builder authenticates with `key-nixbuilder`.
2. **`austin@stirner`, `gitea : mckean`, `monaco : mckean`** exist in 1Password
   but not in the `machines`/`devices` maps in `ssh.nix`. rbw's agent offers
   them; no `ssh.nix` entry is required.
3. **`- COMPROMISED` duplicates** for gitea and GitHub must not be rewired.
4. **`nix-remote`** is already the agenix `key-nixbuilder`; no action.
5. **`nietzsche-monaco`** is in the vault; rbw's agent offers it. Agenix is
   not involved.
6. **iOS device keys** need new keys per device (Termius/Blink) or an export
   path; the 1Password copies are not usable without the app.
7. **Human trial scope** is Private + McKean + Network (989 items), not just
   Private. Kubernetes stays out.
8. **The three template `op://` refs are `LOGIN` items**, not `API_CREDENTIAL`.
   The template comments are stale on that point.
9. **The plaintext `.json` files are stale.** Payloads are current; the
   gitignored JSON working copies are not (see "The agenix SSH keys are
   inventory, not wiring").
10. **`svalbard` is a recipient without a machine.** `secrets/secrets.nix` lists
    it and `ssh/machine-svalbard.age` exists, but `machines/svalbard/` has no
    `configuration.nix`, so auto-discovery never selects it.
11. **External `op` consumers are out of scope.** They are not modified; any
    breakage from removing `op` here is accepted.

## Rewire order

1. **Pre-flight rbw.** `rbw login` and `rbw unlock` (full master, terminal), then
   `rbw list --field=type`; confirm the SSH key items. Remove the
   `- COMPROMISED` items first.
2. **rbw is wired.** `users/austin/rbw.nix` adds `rbw`, `pinentry-tty`, the
   config, the stable socket symlink, and the local-only `SSH_AUTH_SOCK`.
   `ssh.nix` points `IdentityAgent` at it and drops the 1P plumbing.
3. **1Password is unwired.** Agent, CLI, overlay, cask, shell template,
   autostart, polkit, browser allowlist, Safari masApp, `OP_PLUGIN_ALIASES`,
   and the Atuin filter are gone. The GUI remains.
4. **No auto-start agent.** `rbw unlock` in a terminal; `rbw lock` when done.
5. **Validation.** `nix flake check`.

## References

- Inventory: `tmp/1password/{vaults,items,ssh-keys,api-credentials}.json`
  (primary checkout, gitignored, metadata only).
- SSH secrets: `secrets/ssh/machine-*.age`, `secrets/ssh/key-gitea.age`,
  `secrets/ssh/key-github.age`, `secrets/ssh/key-nixbuilder.age`.
  The gitignored `secrets/ssh/*.json` working copies are stale; see above.
- Agenix identity: `systems/common/secrets.nix`
  (`/etc/ssh/ssh_host_ed25519_key`).
- Existing secret-to-file pattern: `machines/_opencode/secrets.nix` (`704eb76`).
- Agent configuration: `users/austin/ssh.nix`,
  `users/austin/{nixos,darwin}/default.nix`, `systems/darwin/default.nix`.
- CLI/template: `systems/nixos/1password.nix`, `users/austin/nixos/1password.nix`,
  `users/austin/1password.nix`, `overlays/1password-cli.nix`.
- GUI/launcher: `users/austin/darwin/homebrew.nix`,
  `users/austin/nixos/hyprland/default.nix`, `users/austin/nixos/i3/default.nix`.
- History: `561044e` (machine/service `.age` files added), `1e2c6db` (`ssh-setup`
  removed), `721994e` (fingerprint placeholders + agent), `704eb76`
  (`age.secrets` → `~/.ssh` path pattern).
