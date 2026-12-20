# Maximum-impermanence policy for disposable virtual machines.
#
# This feature deliberately requires a tmpfs root. The machine still owns the
# durable filesystem layout, but enabling the feature cannot silently turn an
# ordinary persistent root filesystem into a destructive cleanup job.
{ config, inputs, lib, ... }:

let
  cfg = config.features.impermanence;
in
{
  imports = [ inputs.impermanence.nixosModules.impermanence ];

  options.features.impermanence = {
    enable = lib.mkEnableOption "maximum impermanence for a disposable VM";

  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = config.fileSystems."/".fsType == "tmpfs";
          message = "maximum impermanence requires a tmpfs root filesystem";
        }
        {
          assertion = lib.hasAttr "/nix" config.fileSystems;
          message = "impermanence requires an explicit durable /nix filesystem";
        }
        {
          assertion = lib.hasAttr "/persist" config.fileSystems;
          message = "impermanence requires an explicit durable /persist filesystem";
        }
        {
          assertion = lib.hasAttr "/projects" config.fileSystems;
          message = "impermanence requires an explicit durable /projects filesystem";
        }
      ];

      # These are the only mutable paths restored from /persist. /projects is
      # its own durable filesystem and is intentionally not listed here.
      environment.persistence."/persist" = {
        directories = [
          { directory = "/var/lib/nixos"; }
          {
            directory = "/home/austin/.ssh";
            user = "austin";
            group = "users";
            mode = "0700";
          }
          {
            directory = "/home/austin/.config/opencode";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.config/browse";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.local/share/opencode";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.local/share/browse";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.local/state/opencode";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.local/state/browse";
            user = "austin";
            group = "users";
          }
          {
            directory = "/home/austin/.local/state/rex";
            user = "austin";
            group = "users";
          }
          { directory = "/var/lib/opencode"; }
        ];
      };

      # The persisted subdirectories are bind-mounted below /home/austin, but
      # the parent directories live on the tmpfs root. Ensure they belong to
      # the interactive user before Home Manager activation and the services
      # that run as that user.
      systemd.tmpfiles.rules = [
        "d /home/austin 0700 austin users -"
        "d /home/austin/.config 0755 austin users -"
        "d /home/austin/.local 0755 austin users -"
        "d /home/austin/.local/share 0755 austin users -"
        "d /home/austin/.local/state 0755 austin users -"
        "d /persist/home/austin 0700 austin users -"
        "d /persist/home/austin/.config 0755 austin users -"
        "d /persist/home/austin/.local 0755 austin users -"
        "d /persist/home/austin/.local/share 0755 austin users -"
        "d /persist/home/austin/.local/state 0755 austin users -"
        "d /nix/var/nix/profiles/per-user/austin 0755 austin users -"
      ];

      environment.etc."impermanence-policy.txt".text = ''
        This VM uses a tmpfs root filesystem and starts with a fresh root at boot.
        Durable mounts: /nix, /persist, /projects.
        Preserve only:
          /persist/etc/ssh/ssh_host_*_key
          /persist/sandbox/
          /var/lib/nixos
          /home/austin/.ssh
          /home/austin/.config/browse
          /home/austin/.local/share/browse
          /home/austin/.local/share/opencode
          /home/austin/.local/state/browse
          /home/austin/.local/state/opencode
          /home/austin/.local/state/rex
          /home/austin/.config/opencode
          /var/lib/opencode
          /projects
      '';
    })
    {

      # Selecting the feature in machine metadata is itself the opt-in.  The
      # filesystem assertions above still require an explicit, safe VM layout.
      features.impermanence.enable = lib.mkDefault true;
    }
  ];
}
