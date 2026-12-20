# OpenCode Browse

The `opencode-browse` feature makes a machine an OpenCode Browse **agent host**:
OpenCode runs `browse mcp` as its MCP server. Each host's relay is loopback-only
by default and pairs with the Chromium extension on the same machine.

The current topology keeps one target per agent host:

- **Monaco**: local OpenCode -> Monaco relay -> Monaco Chromium.
- **Sandboxes**: sandbox OpenCode -> SSH to Monaco -> Monaco's local
  `browse mcp` -> Monaco relay -> Monaco Chromium.
- **Silver, molybdenum, siberia, plutonium**: local OpenCode -> local relay ->
  local Chromium only.

Sandboxes use Monaco's relay through a restricted SSH forced command. A single
Chromium profile can then serve Monaco and all sandbox agents without exposing
a relay port to the network.

## Relay and extension

- The `browse` wrapper at `/run/current-system/sw/bin/browse` sets
  `OPENCODE_BROWSER_AUTO_UPDATE=off` and `OPENCODE_BROWSER_PORT=19988`, then
  runs the pinned package.
- Home Manager activation seeds `~/.config/browse/config.json` with
  `hostname = "127.0.0.1"` by default, preserving other keys and refusing to
  overwrite invalid JSON. `features.opencode-browse.relayHostname` can be set
  to `0.0.0.0` for the older remote-extension mode; only that mode opens TCP
  19988 on the NixOS firewall to `trustedSourceCidrs`.
- Chromium on workstation profiles gets the pinned OpenCode Browse extension
  from its external-extension manifest. Linux workstations install
  `ungoogled-chromium`; Darwin workstations use the existing Homebrew
  `ungoogled-chromium` cask. Sandboxes do not install a browser.
- Pair the extension on Monaco with Monaco's local relay. Silver and the other
  workstations pair their local Chromium with their own local relay when used.
  A browser profile connects to one relay address at a time.

## Sandbox-to-Monaco MCP routing

`machines/opencode/browse-client.nix` is imported by the four per-sandbox
configurations and sets:

- `mcpHost = "monaco.impetuo.us"`
- `mcpUseSudo = true`
- `mcpHostPublicKey` from `lib/opencode-browse-keys.nix`

When `mcpHost` is set, the wrapper intercepts only the `mcp` subcommand and
runs:

```sh
ssh monaco.impetuo.us /run/current-system/sw/bin/browse mcp
```

The SSH client uses the sandbox's persisted host key
(`/persist/etc/ssh/ssh_host_ed25519_key`, run through passwordless
`/run/wrappers/bin/sudo -n` because it is root-only), ignores user SSH config,
pins Monaco's host key with `StrictHostKeyChecking=yes` from a Nix-store
`known_hosts` file, disables agents/forwarding/TTY, and keeps the MCP stdio
stream clean. SSH failure is reported as an error and does not fall back to a
local sandbox relay. Other `browse` subcommands (`status`, `pair`, etc.) remain
local.

On Monaco, `users/austin/ssh.nix` appends each sandbox's public host key to
`~/.ssh/authorized_keys` with:

```text
restrict,from="10.1.50.0/24",command="/run/current-system/sw/bin/browse mcp" ssh-ed25519 ...
```

- Sandbox private keys never leave their sandbox; Monaco only receives public
  keys.
- The sandbox host key is unique per sandbox and is already declared in
  `secrets/secrets.nix`.
- The restricted key cannot open a shell, allocate a PTY, forward ports/agents
  or run any command other than `browse mcp`.
- Shared relay tokens are not copied to sandboxes.
- Only the configured sandboxes are authorized on Monaco; other workstations
  are self-only.

The shared OpenCode config keeps the same
`/run/current-system/sw/bin/browse mcp` entry on every host.

## Sandbox persistence

`features.impermanence` preserves:

- `/home/austin/.config/browse`
- `/home/austin/.local/share/browse`
- `/home/austin/.local/state/browse`

## Security

- The relay-to-extension connection is not encrypted by browse, so it stays on
  loopback in the default topology. The sandbox-to-Monaco SSH connection is
  encrypted and restricted to Monaco's forced Browse MCP command.
- Browse drives the browser's real profile, including its cookies and logins.
  Keep agent-controlled Chromium profiles separate from personal profiles and
  be deliberate about which sites are signed in.
- `browse` self-updates are disabled; updates are explicit Nix bumps of both
  the CLI package and extension CRX in `overlays/opencode-browse.nix`. Keep them
  at the same upstream version to avoid protocol skew.
- If a relay previously ran with the old `0.0.0.0` configuration, run
  `browse restart` after switching (or reboot) so it binds loopback only.
