# Reusable OpenCode v2 Proxmox template.
{ config, lib, modulesPath, opencode, pkgs, ... }:

let
  inherit (lib) mkDefault mkForce;

  # The NixOS disk-image builder runs its copy/mkfs phase inside QEMU. Enable
  # parallel execution for that VM and cap it so it does not consume every
  # core on the shared remote builder.
  parallelImageBuildOverlay = final: prev: {
    # make-disk-image.nix invokes cptofs inside the image-builder VM.  cptofs
    # uses LKL to walk the staging tree, which is exposed to that VM through
    # virtiofs.  On the remote builder this produces thousands of silent
    # `Invalid argument` readdir failures and can yield a truncated image.
    # Replace only cptofs with mkfs.ext4's native directory-population mode;
    # loop devices are not available inside the image-builder VM.
    lkl = prev.symlinkJoin {
      name = "lkl-with-safe-cptofs";
      paths = [ prev.lkl.out ];
      postBuild = ''
          rm "$out/bin/cptofs"
        install -m 755 /dev/stdin "$out/bin/cptofs" <<'EOF'
          #!${final.runtimeShell}
          set -euo pipefail

          partition=""
          image=""
          sources=()

          while (($#)); do
            case "$1" in
              -p)
                shift
                ;;
              -P)
                partition="$2"
                shift 2
                ;;
              -t)
                shift 2
                ;;
              -i)
                image="$2"
                shift 2
                ;;
              --)
                shift
                sources+=("$@")
                break
                ;;
              *)
                sources+=("$1")
                shift
                ;;
            esac
          done

          last=$((''${#sources[@]} - 1))
          destination="''${sources[$last]}"
          unset "sources[$last]"
          test -n "$image"
          test -n "$destination"

        if [ "$partition" != 1 ]; then
          echo "safe cptofs only supports partition 1" >&2
          exit 2
        fi

        staging=$(mktemp -d)
        filesystem=$(mktemp "$image.fs.XXXXXX")
        cleanup() {
          rm -rf "$staging"
          rm -f "$filesystem"
        }
        trap cleanup EXIT

        for source in "''${sources[@]}"; do
          cp -a "$source" "$staging/"
        done
        # e2fsdroid, used by mkfs.ext4 -d, normalizes the source tree while
        # populating the filesystem.  cp -a preserved the Nix store's
        # read-only modes, so make the temporary copy writable first.
        chmod -R u+w "$staging"

        offset=$((1024 * 1024))
        uuid=$(blkid -p -o value -s UUID --offset "$offset" "$image")
        label=$(blkid -p -o value -s LABEL --offset "$offset" "$image")
        test -n "$uuid"
        test -n "$label"
        blocks=$(( ($(stat -c %s "$image") - offset) / 4096 ))
        truncate -s "$((blocks * 4096))" "$filesystem"
        mkfs.ext4 -b 4096 -F -L "$label" -U "$uuid" -d "$staging" \
          "$filesystem" "$blocks"
        dd if="$filesystem" of="$image" bs=4096 \
          seek="$((offset / 4096))" conv=notrunc status=none
        sync
        EOF
      '';
    };

    vmTools = prev.vmTools // {
      runInLinuxVM = drv:
        prev.vmTools.runInLinuxVM (
          drv.overrideAttrs (_: {
            enableParallelBuilding = true;
            env.NIX_BUILD_CORES = "8";
          })
        );
    };
  };
in
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    (modulesPath + "/virtualisation/proxmox-image.nix")
    ./secrets.nix
  ];

  nixpkgs.overlays = [ parallelImageBuildOverlay ];

  # Clones receive their final hostname from Proxmox cloud-init.
  networking.hostName = mkDefault "opencode";

  proxmox.qemuConf = {
    bios = "seabios";
    cores = 2;
    memory = 4096;
    name = "NixOS-OPENCODE-${config.system.nixos.label}";
    net0 = "virtio,bridge=vmbr0,tag=50";
  };

  image.baseName = "NixOS-OPENCODE-${config.system.nixos.label}";

  proxmox.partitionTableType = "legacy";
  # Fixed-size durable disk so /nix has room for local nixos-rebuild runs and
  # a couple of generations. The image is mostly empty and stays thin on ZFS.
  virtualisation.diskSize = 16384; # 16 GiB, in MiB

  # The image-builder disk is labeled `nixos`. Its existing /nix and /boot
  # directories are exposed from one durable mount below. The root itself is a
  # fresh tmpfs on every boot. Two additional labeled disks are attached before
  # converting the VM into a Proxmox template.
  fileSystems."/" = mkForce {
    device = "none";
    fsType = "tmpfs";
    options = [ "mode=0755" "size=25%" ];
  };

  fileSystems."/nix-durable" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "noatime" ];
  };

  # Bind the directories from the image filesystem rather than mounting the
  # same filesystem at both paths. These mounts are needed in stage 1 so that
  # /nix/store is available before stage 2 starts.
  fileSystems."/nix" = {
    device = "/nix-durable/nix";
    fsType = "none";
    neededForBoot = true;
    depends = [ "/nix-durable" ];
    options = [ "bind" ];
  };

  fileSystems."/boot" = {
    device = "/nix-durable/boot";
    fsType = "none";
    neededForBoot = true;
    depends = [ "/nix-durable" ];
    options = [ "bind" ];
  };

  fileSystems."/persist" = {
    device = "/dev/disk/by-label/persist";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "noatime" ];
  };

  fileSystems."/projects" = {
    device = "/dev/disk/by-label/projects";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "noatime" ];
  };

  systemd.tmpfiles.rules = [
    "d /projects 2770 austin projects -"
    "d /persist 0750 root root -"
    "d /persist/etc/ssh 0755 root root -"
  ];

  users.groups.projects = { };

  # The sandbox is disposable, so the agent may have passwordless sudo. The
  # VM boundary and the Proxmox template are the security controls, not
  # in-VM least privilege.
  security.sudo.wheelNeedsPassword = false;

  # Do not carry Austin's normal password hash into the sandbox. SSH key
  # authentication is independent of the hash; the Proxmox console gets a
  # recovery shell through autologin.
  users.users.austin.hashedPassword = mkForce null;
  services.getty.autologinUser = "austin";

  # Keep the Rex personal server alive while the agent is logged out; the
  # interactive OpenCode TUI and the OpenCode server share Austin's state.
  users.users.austin.linger = true;
  features.opencode.user = "austin";

  # Sandbox clients: Monaco and the iOS devices. Add Linux clients here when
  # Rex for Linux is available.
  users.users.austin.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEi5vWCZakanx3my3yk8XrGItqffYec/XKtLW+kbrlJ2 monaco"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHoANHywPMoqstT5RNJ/s1rd43C47Iw4gO6RRjLK7FLR bradley"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIm56by8poUWuitW20966Mjw+MiVowwtZQR39rbYASm1 halsey"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL5iqDoFpbUH1RmiCGLqfmXzjo1RBZePpZDXaF9bKF1Q nimitz"
  ];

  services.openssh = {
    enable = true;
    openFirewall = false;
    # Host keys live on the durable disk so they survive reboots. sshd-keygen
    # creates them there on first boot.
    hostKeys = [
      {
        type = "ed25519";
        path = "/persist/etc/ssh/ssh_host_ed25519_key";
      }
      {
        type = "rsa";
        path = "/persist/etc/ssh/ssh_host_rsa_key";
      }
      {
        type = "ecdsa";
        path = "/persist/etc/ssh/ssh_host_ecdsa_key";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "austin" ];
      # ETM variants first (preferred). The non-ETM variants are for clients
      # that only implement hmac-sha2-256, e.g. some iOS SSH libraries.
      Macs = [
        "hmac-sha2-512-etm@openssh.com"
        "hmac-sha2-256-etm@openssh.com"
        "umac-128-etm@openssh.com"
        "hmac-sha2-512"
        "hmac-sha2-256"
      ];
    };
  };

  # The sandbox has no durable system logs, and logrotate's config check fails
  # on the store-owned config, which marks every switch failed.
  services.logrotate.enable = false;

  # The sandbox VLAN is the network boundary. Allow SSH and the OpenCode HTTP
  # API only from the private 10/8 space; all other input is dropped. These
  # rules run before the firewall's final reject rule.
  networking.firewall.extraCommands = ''
    # IPv4-only source rules; do not use ip46tables here, because the
    # matching ip6tables command would reject the IPv4 source and abort the
    # firewall script before the remaining rules are installed.
    iptables -w -A nixos-fw -p tcp --dport 22 -s 10.0.0.0/8 -j nixos-fw-accept
    iptables -w -A nixos-fw -p tcp --dport 4096 -s 10.0.0.0/8 -j nixos-fw-accept
  '';

  # v2 managed-service mode persists its generated Basic Auth password in the
  # service user's OpenCode config. This helper prints the pairing QR code as
  # that user, without putting the password in the Nix configuration.
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "opencode-pair" ''
      exec ${opencode}/bin/opencode pair "$@"
    '')
  ];

  # Keep the virtual profile desktop-free while providing a usable SSH shell.
  home-manager.users.austin = mkForce ({ config, ... }: {
    home = {
      username = "austin";
      homeDirectory = "/home/austin";
      stateVersion = "24.05";
    };

    xdg.enable = true;
    programs = {
      home-manager.enable = true;
      zsh.enable = true;
      ssh = {
        enable = true;
        enableDefaultConfig = false;
        settings."*" = {
          IdentitiesOnly = "yes";
          StrictHostKeyChecking = "accept-new";
        };
      };

      # Interactive tooling. Compilers/runtimes stay out of the base image;
      # use a project dev shell for those.
      neovim = {
        enable = true;
        defaultEditor = true;
      };
      eza.enable = true;
      fzf.enable = true;
      direnv = {
        enable = true;
        nix-direnv.enable = true;
      };
      git = {
        enable = true;
        settings = {
          user = {
            name = "Andrew Austin";
            email = "austin@impetuo.us";
          };
          init.defaultBranch = "master";
          # Set an upstream on the first push, so branches an agent creates
          # from a local default branch (instead of origin/<branch>) still get
          # pull/push tracking without an explicit `-u`.
          push.autoSetupRemote = true;
          # Select the per-repo deploy key from the remote path. Installed by
          # the sandbox-projects feature at this stable system path.
          core.sshCommand = "/run/current-system/sw/bin/git-ssh";
        };
      };
      delta = {
        enable = true;
        enableGitIntegration = true;
        options = {
          line-numbers = true;
          side-by-side = true;
        };
      };
      lazygit = {
        enable = true;
        settings.git.mainBranches = [ "master" "dev" ];
      };
    };

    # Run the personal Rex server for this account. Linger is enabled in the
    # system configuration above so it survives logout and VM boot.
    services.rex.enable = true;

    # Non-interactive SSH does not source the Home Manager profile, but Rex
    # checks ~/.local/bin explicitly for its CLI.
    home.file.".local/bin/rex".source =
      "${config.programs.rex.package}/bin/rex";
  });

  # Hostname-keyed provisioning. sandbox/hosts.nix maps the CloudInit
  # hostname to its projects; the key material is selected from the decrypted
  # sandbox secret by the same hostname at boot. There is no controller step.
  sandbox.provision = {
    enable = true;
    keySecretFile = "/etc/sandbox/secrets.age";
    hosts = import ../../sandbox/hosts.nix;
  };

  system.stateVersion = "26.05";
}
