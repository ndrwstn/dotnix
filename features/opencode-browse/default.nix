# OpenCode Browse relay support for agent hosts.
#
# OpenCode runs `browse mcp` inside the same account as the agent. The relay
# binds the network so a browser on another machine (for example Monaco or
# Silver) can pair with it and connect its extension. The relay HTTP API stays
# loopback-only; only the extension link listens on the network.
{ config, lib, options, pkgs, ... }:

let
  cfg = config.features.opencode-browse;

  # This wrapper pins the port and disables self-updates because Nix owns the
  # binary at the package path.
  browseWrapper = pkgs.writeShellScriptBin "browse" ''
    export OPENCODE_BROWSER_AUTO_UPDATE=off
    export OPENCODE_BROWSER_PORT=${toString cfg.port}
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
        TCP port the Browse relay listens on for browser extensions. Keep this
        at 19988 unless the matching extension configuration is updated too.
      '';
    };

    trustedSourceCidrs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "10.0.0.0/8" "100.64.0.0/10" ];
      description = ''
        IPv4 source CIDRs permitted to reach the Browse relay's extension
        endpoint. The relay connection is not encrypted by browse itself, so
        restrict this to trusted LAN/VLAN/Tailscale ranges.
      '';
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = cfg.trustedSourceCidrs != [ ];
          message = "features.opencode-browse.trustedSourceCidrs must contain at least one trusted source CIDR.";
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
                  if [ "$(${pkgs.jq}/bin/jq -r '.hostname // empty' "$file")" != "0.0.0.0" ]; then
                    tmp="$file.tmp.$$"
                    ${pkgs.jq}/bin/jq --arg hostname "0.0.0.0" '.hostname = $hostname' "$file" > "$tmp"
                    chmod 600 "$tmp"
                    mv -f "$tmp" "$file"
                  fi
                else
                  tmp="$file.tmp.$$"
                  printf '{"hostname":"0.0.0.0"}\n' > "$tmp"
                  chmod 600 "$tmp"
                  mv -f "$tmp" "$file"
                fi
              '';
          })
      ];
    }

    # Only define the firewall option where the NixOS firewall module exists.
    # Using optionalAttrs on the option set keeps nix-darwin from seeing a
    # definition for an option it does not declare.
    (lib.optionalAttrs (options ? networking.firewall) {
      # Open only the extension endpoint, and only from trusted networks; the
      # HTTP API stays bound to 127.0.0.1. Source-only IPv4 rules avoid the
      # ip6tables rejection issue noted in the sandbox firewall config.
      networking.firewall.extraCommands = ''
        # OpenCode Browse relay extension endpoint.
        ${firewallRules}
      '';
    })
  ];
}
