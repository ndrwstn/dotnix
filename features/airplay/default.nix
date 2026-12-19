# features/airplay/default.nix
# AirPlay receiver stack (NQPTP, Shairport Sync, Avahi, UxPlay, firewall).
{ config, lib, pkgs, unstable, ... }:

let
  cfg = config.features.airplay;
  shairportPackage = unstable.shairport-sync.override { enableAirplay2 = true; };
  shairportConfig = pkgs.writeText "shairport-sync.conf" ''
    general =
    {
      name = "${config.networking.hostName}";
      output_backend = "pulseaudio";
      mdns_backend = "avahi";

      // Let the iPhone control volume directly without being limited to
      // a percentage of the system volume. shairport-sync sets the stream
      // volume in PulseAudio, which PipeWire applies to the output.
      ignore_volume_control = "no";
    };
  '';
  waitForRuntimeDependencies = pkgs.writeShellScript "shairport-sync-wait-for-runtime" ''
    set -eu

    for _ in {1..60}; do
      if [ -S "''${XDG_RUNTIME_DIR}/pulse/native" ]; then
        break
      fi
      ${pkgs.coreutils}/bin/sleep 1
    done

    test -S "''${XDG_RUNTIME_DIR}/pulse/native"

    for _ in {1..30}; do
      if ${pkgs.systemd}/bin/systemctl is-active --quiet nqptp.service; then
        break
      fi
      ${pkgs.coreutils}/bin/sleep 1
    done

    ${pkgs.systemd}/bin/systemctl is-active --quiet nqptp.service
    test -r /dev/shm/nqptp
  '';

  firewallInterface =
    lib.optionalString (cfg.trustedInterface != null)
      "-i ${lib.escapeShellArg cfg.trustedInterface} ";

  firewallRule = proto: dport: cidr: ''
    iptables -w -A nixos-fw ${firewallInterface}-s ${lib.escapeShellArg cidr} -p ${proto} --dport ${dport} -j nixos-fw-accept
  '';

  firewallRules = lib.concatMapStrings
    (cidr: ''
      # TCP/AirPlay 1 compatibility, RTSP/AirPlay 2, and ephemeral AirPlay 2 control.
      ${firewallRule "tcp" "5000" cidr}
      ${firewallRule "tcp" "7000" cidr}
      ${firewallRule "tcp" "32768:60999" cidr}
      # mDNS/AirPlay discovery, NQPTP PTP timing, audio control, and ephemeral audio.
      ${firewallRule "udp" "5353" cidr}
      ${firewallRule "udp" "319:320" cidr}
      ${firewallRule "udp" "6000:6009" cidr}
      ${firewallRule "udp" "32768:60999" cidr}
    '')
    cfg.trustedSourceCidrs;
in
{
  options.features.airplay = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "austin";
      description = "User whose Home Manager profile runs the Shairport Sync receiver.";
    };

    trustedInterface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        LAN interface on which AirPlay ports are accepted. If null, source
        CIDRs alone restrict access.
      '';
    };

    trustedSourceCidrs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        IPv4 source CIDRs permitted to reach the AirPlay receiver. At least
        one CIDR is required.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = cfg.trustedSourceCidrs != [ ];
        message = "features.airplay.trustedSourceCidrs must contain at least one trusted source CIDR.";
      }
    ];

    # nqptp — precision timing daemon required by AirPlay 2 (shairport-sync).
    # Runs as a system service (system user 'nqptp') since it only needs network
    # access and has no dependency on the desktop session.
    users.users.nqptp = {
      isSystemUser = true;
      group = "nqptp";
      description = "NQPTP daemon user";
    };
    users.groups.nqptp = { };

    systemd.services.nqptp = {
      description = "NQPTP -- Not Quite PTP";
      requires = [ "network-online.target" ];
      after = [ "network.target" "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = "${pkgs.nqptp}/bin/nqptp";
        User = "nqptp";
        Group = "nqptp";
        AmbientCapabilities = "CAP_NET_BIND_SERVICE";
        Restart = "on-failure";
      };
    };

    # Enable Avahi mDNS/Bonjour for AirPlay service discovery. Firewall access
    # is scoped below rather than opened globally by the Avahi module.
    services.avahi = {
      enable = true;
      openFirewall = false;
      publish.enable = true;
      publish.userServices = true;
      nssmdns4 = false;
      nssmdns6 = false;
    };

    # Enable AirPlay video mirroring (UxPlay — manual launch via `uxplay`).
    environment.systemPackages = [ pkgs.uxplay ];

    # AirPlay 2 firewall ports. The ephemeral range is required by
    # shairport-sync for dynamically allocated audio/control ports; restrict
    # it to the trusted LAN interface and source networks instead of opening
    # it globally on every interface.
    # See: https://github.com/mikebrady/shairport-sync/blob/master/TROUBLESHOOTING.md
    networking.firewall.extraCommands = firewallRules;

    home-manager.users.${cfg.user} = {
      home.packages = [ shairportPackage ];

      systemd.user.services.shairport-sync = {
        Unit = {
          Description = "Shairport Sync AirPlay receiver";
          Wants = [
            "pipewire.service"
            "pipewire-pulse.socket"
            "wireplumber.service"
          ];
          After = [
            "pipewire.service"
            "pipewire-pulse.socket"
            "wireplumber.service"
          ];
          PartOf = [ "graphical-session.target" ];
        };

        Service = {
          Type = "simple";
          ExecStartPre = waitForRuntimeDependencies;
          ExecStart = "${lib.getExe shairportPackage} -c ${shairportConfig}";
          Restart = "on-failure";
          RestartSec = "5s";
          Environment = [
            "PULSE_SERVER=unix:%t/pulse/native"
          ];
        };

        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };
    };
  };
}
