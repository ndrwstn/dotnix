# OpenCode Browse relay support and optional remote MCP routing.
#
# On every host the relay itself listens on loopback by default: the local
# Chromium extension connects to it on the same machine. When `mcpHost` is set,
# the `browse mcp` subcommand is run over SSH on that relay/browser host so
# several agent hosts can share its single browser profile and local relay.
# Other browse subcommands stay local for diagnostics.
{ config, lib, options, pkgs, ... }:

let
  cfg = config.features.opencode-browse;

  knownHostName =
    if cfg.mcpPort == 22
    then cfg.mcpHost
    else "[${cfg.mcpHost}]:${toString cfg.mcpPort}";

  knownHostsFile = pkgs.writeText "opencode-browse-known-hosts" (
    if cfg.mcpHost == null
    then ""
    else "${knownHostName} ${cfg.mcpHostPublicKey}\n"
  );

  # This wrapper pins the port and disables self-updates because Nix owns the
  # binary at the package path. With mcpHost set, only `browse mcp` is routed
  # through SSH to the relay host; every other subcommand remains local.
  browseWrapper = pkgs.writeShellScriptBin "browse" ''
    export OPENCODE_BROWSER_AUTO_UPDATE=off
    export OPENCODE_BROWSER_PORT=${toString cfg.port}

    ${lib.optionalString (cfg.mcpHost != null) ''
      if [ "$#" -gt 0 ] && [ "$1" = "mcp" ]; then
        if [ "$#" -ne 1 ]; then
          echo "opencode-browse: remote Browse MCP routing only supports 'browse mcp'" >&2
          exit 2
        fi

        ssh_args=(
          -F /dev/null
          -T
          -i ${lib.escapeShellArg cfg.mcpIdentityFile}
          -p ${toString cfg.mcpPort}
          -l ${lib.escapeShellArg cfg.mcpUser}
          -o IdentitiesOnly=yes
          -o IdentityAgent=none
          -o PreferredAuthentications=publickey
          -o BatchMode=yes
          -o StrictHostKeyChecking=yes
          -o UserKnownHostsFile=${lib.escapeShellArg knownHostsFile}
          -o GlobalKnownHostsFile=/dev/null
          -o ControlMaster=no
          -o ControlPath=none
          -o ClearAllForwardings=yes
          -o RequestTTY=no
          -o ConnectTimeout=10
          -o ServerAliveInterval=30
          -o ServerAliveCountMax=3
          -o LogLevel=ERROR
          ${lib.escapeShellArg cfg.mcpHost}
          ${lib.escapeShellArg "${cfg.mcpRemoteBrowse} mcp"}
        )

        if [ "${lib.boolToString cfg.mcpUseSudo}" = "true" ]; then
          /run/wrappers/bin/sudo -n ${pkgs.openssh}/bin/ssh "''${ssh_args[@]}"
        else
          ${pkgs.openssh}/bin/ssh "''${ssh_args[@]}"
        fi
        status=$?
        if [ "$status" -ne 0 ]; then
          echo "opencode-browse: remote Browse MCP via ${lib.escapeShellArg cfg.mcpHost} failed (ssh exit $status)" >&2
        fi
        exit "$status"
      fi
    ''}
    exec ${pkgs.opencode-browse}/bin/browse "$@"
  '';

  firewallRule = cidr: ''
    iptables -w -A nixos-fw -p tcp --dport ${toString cfg.port} -s ${lib.escapeShellArg cidr} -j nixos-fw-accept
  '';

  firewallRules = lib.concatMapStrings firewallRule cfg.trustedSourceCidrs;
in
{
  options.features.opencode-browse = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "austin";
      description = ''
        User whose Home Manager profile seeds the relay configuration and
        whose OpenCode sessions run the Browse MCP server.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 19988;
      description = ''
        Local TCP port the Browse relay listens on for browser extensions. Keep
        this at 19988 unless the matching extension configuration is updated.
      '';
    };

    relayHostname = lib.mkOption {
      type = lib.types.enum [ "127.0.0.1" "0.0.0.0" ];
      default = "127.0.0.1";
      description = ''
        Address the Browse relay listens on for browser extensions. The
        default keeps the relay loopback-only; 0.0.0.0 exposes the extension
        endpoint on the network for remote browser extensions and opens the
        firewall to trustedSourceCidrs.
      '';
    };

    trustedSourceCidrs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "10.0.0.0/8" "100.64.0.0/10" ];
      description = ''
        IPv4 source CIDRs permitted to reach the Browse relay's extension
        endpoint when relayHostname is 0.0.0.0. The relay connection is not
        encrypted by browse itself, so restrict this to trusted LAN/VLAN/
        Tailscale ranges.
      '';
    };

    mcpHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Optional relay/browser host whose local Browse MCP server should be
        run over SSH for the `browse mcp` subcommand. Other browse subcommands
        continue to run locally. The target host must authorize this host's
        public key for the forced `browse mcp` command.
      '';
    };

    mcpUser = lib.mkOption {
      type = lib.types.str;
      default = "austin";
      description = "SSH user for the remote Browse MCP connection.";
    };

    mcpPort = lib.mkOption {
      type = lib.types.port;
      default = 22;
      description = "SSH port for the remote Browse MCP connection.";
    };

    mcpHostPublicKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        SSH host public key for mcpHost, used to generate a fixed known_hosts
        file with StrictHostKeyChecking=yes. Required when mcpHost is set.
      '';
    };

    mcpIdentityFile = lib.mkOption {
      type = lib.types.str;
      default = "/persist/etc/ssh/ssh_host_ed25519_key";
      description = ''
        SSH private key used as the client identity for remote Browse MCP.
        This defaults to the per-sandbox persisted host key.
      '';
    };

    mcpUseSudo = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run the SSH client through /run/wrappers/bin/sudo -n. Required on
        sandboxes because their host key is root-only.
      '';
    };

    mcpRemoteBrowse = lib.mkOption {
      type = lib.types.str;
      default = "/run/current-system/sw/bin/browse";
      description = "Absolute browse wrapper path on the remote relay host.";
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = cfg.relayHostname != "0.0.0.0" || cfg.trustedSourceCidrs != [ ];
          message = "features.opencode-browse.trustedSourceCidrs must contain at least one trusted source CIDR when relayHostname is 0.0.0.0.";
        }
        {
          assertion = cfg.mcpHost == null || (cfg.mcpHostPublicKey != null && lib.hasPrefix "ssh-" cfg.mcpHostPublicKey);
          message = "features.opencode-browse.mcpHostPublicKey must be an SSH public key when mcpHost is set.";
        }
        {
          assertion = !cfg.mcpUseSudo || pkgs.stdenv.isLinux;
          message = "features.opencode-browse.mcpUseSudo is only supported on Linux hosts.";
        }
      ];

      environment.systemPackages = [ browseWrapper ];

      # Use a shared Home Manager module so this also applies when a machine
      # (such as an OpenCode sandbox) replaces users.austin with mkForce.
      home-manager.sharedModules = [
        ({ config, lib, pkgs, ... }:
          lib.mkIf (config.home.username == cfg.user) {
            home.activation.opencodeBrowseRelayConfig =
              lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                set -eu

                dir="$HOME/.config/browse"
                file="$dir/config.json"
                relay_hostname=${lib.escapeShellArg cfg.relayHostname}

                if [ -L "$dir" ]; then
                  echo "opencode-browse: refusing symlinked config directory $dir" >&2
                  exit 1
                fi

                mkdir -p "$dir"
                chmod 700 "$dir"

                if [ -e "$file" ] || [ -L "$file" ]; then
                  if ! ${pkgs.jq}/bin/jq -e 'type == "object"' "$file" >/dev/null 2>&1; then
                    echo "opencode-browse: refusing to overwrite invalid $file" >&2
                    exit 1
                  fi
                  if [ "$(${pkgs.jq}/bin/jq -r '.hostname // empty' "$file")" != "$relay_hostname" ]; then
                    tmp="$file.tmp.$$"
                    ${pkgs.jq}/bin/jq --arg hostname "$relay_hostname" '.hostname = $hostname' "$file" > "$tmp"
                    chmod 600 "$tmp"
                    mv -f "$tmp" "$file"
                  fi
                else
                  tmp="$file.tmp.$$"
                  printf '{"hostname":"%s"}\n' "$relay_hostname" > "$tmp"
                  chmod 600 "$tmp"
                  mv -f "$tmp" "$file"
                fi
              '';
          })
      ];
    }

    # Only define the firewall option where the NixOS firewall module exists.
    # The definition itself is conditional so other platforms never see it.
    (lib.optionalAttrs (options ? networking.firewall) {
      # Only expose the extension WebSocket on the network when explicitly
      # requested. The HTTP API stays bound to 127.0.0.1. Source-only IPv4
      # rules avoid the ip6tables rejection issue noted in the sandbox
      # firewall config.
      networking.firewall.extraCommands = lib.mkIf (cfg.relayHostname == "0.0.0.0") ''
        # OpenCode Browse relay extension endpoint.
        ${firewallRules}
      '';
    })
  ];
}
