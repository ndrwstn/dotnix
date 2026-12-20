# OpenCode Browse

The `opencode-browse` feature makes a machine an OpenCode Browse **agent host**:
OpenCode's MCP server `browse mcp` runs a relay that a Chromium extension on
another machine (or the same machine) connects to over the network. Agents on
the host can then drive that browser's tabs using its existing logins.

Hosts selected in this repository currently include all OpenCode sandboxes and
workstations. The intended browser hosts are Monaco and Silver; any workstation
can drive either browser once their extension is paired with the agent host's
relay.

## Architecture

- `browse` is installed as a wrapper at `/run/current-system/sw/bin/browse`.
  The wrapper sets `OPENCODE_BROWSER_PORT=19988` and
  `OPENCODE_BROWSER_AUTO_UPDATE=off`, then runs the pinned Nix package.
- OpenCode starts `browse mcp` from its MCP server configuration. The relay
  starts on demand and listens on `0.0.0.0:19988` for browser extensions. Its
  HTTP API remains bound to `127.0.0.1`.
- The relay hostname (`0.0.0.0`) is seeded into
  `~/.config/browse/config.json` during Home Manager activation for the
  configured user. The activation preserves other browse settings and refuses
  to overwrite invalid JSON.
- On NixOS, the firewall accepts TCP 19988 only from
  `features.opencode-browse.trustedSourceCidrs` (default `10.0.0.0/8` and
  Tailscale `100.64.0.0/10`). On Darwin, allow incoming connections for the
  `browse` binary if the macOS application firewall is enabled.
- Chromium on workstation profiles gets the pinned OpenCode Browse extension
  from its external-extension manifest. On Linux that also installs
  `ungoogled-chromium`; on Darwin it uses the existing Homebrew
  `ungoogled-chromium` cask. Sandboxes do not install a browser.

## Pairing a browser

1. On the agent host, print a one-time pairing code:

   ```bash
   ssh <agent-host> browse pair
   ```

   The code is valid for 10 minutes. The relay address printed by `browse pair`
   is the host's reachable IP or hostname; port 19988 is the default.

2. In Chromium on the browser host, open the OpenCode Browse extension options
   and choose **Connect an agent on another computer**.
3. Enter the relay address (for example `epinephrine.impetuo.us` or
   `silver.impetuo.us`) and the pairing code.
4. Repeat for each relay/browser combination that should be allowed. Pairings
   are stored in both the relay's data directory and the browser profile, so
   they survive restarts. Switching between previously paired relays only
   requires changing the extension's relay address; no new code is needed.

A browser profile can connect to one relay address at a time. Separate
profiles allow concurrent relays. One relay can serve several connected
browsers at once, and agents can select a browser per tab.

## Sandbox persistence

`features.impermanence` preserves:

- `/home/austin/.config/browse`
- `/home/austin/.local/share/browse`
- `/home/austin/.local/state/browse`

Browser pairings and the relay token survive sandbox reboots. A reimaged VM
needs new pairing codes because the relay-side tokens are lost.

## Security

- The relay-to-extension connection is not encrypted by browse. Restrict port
  19988 to trusted networks (LAN/VLAN/Tailscale); never expose it to the open
  internet.
- Browse drives the browser's real profile, including its cookies and logins.
  Keep agent-controlled Chromium profiles separate from personal profiles and
  be deliberate about which sites are signed in.
- Pairing codes are one-time, short-lived, and exchanged for per-browser tokens
  over the relay connection.
- `browse` self-updates are disabled; updates are explicit Nix bumps of both
  the CLI package and extension CRX in `overlays/opencode-browse.nix`. Keep them
  at the same upstream version to avoid protocol skew.
- After a switch changes the relay hostname or a previously running relay used
  the old setting, restart it with `browse restart` (or let the next MCP
  session start it on demand).
