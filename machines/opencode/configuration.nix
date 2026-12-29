# Reusable OpenCode v2 Proxmox template.
{ config, inputs, lib, modulesPath, opencode, pkgs, ... }:

let
  cfg = config.opencodeTemplate;
  inherit (lib) mkDefault mkForce;
  rexConfig = inputs."rex-config";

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
          fstype=""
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
                fstype="$2"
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
        if [ "$fstype" != "ext4" ]; then
          echo "safe cptofs only supports ext4 (got '$fstype')" >&2
          exit 2
        fi
        if [ "$destination" != "/" ]; then
          echo "safe cptofs only supports destination / (got '$destination')" >&2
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

        if ! partition_dump=$(sfdisk --dump "$image"); then
          echo "safe cptofs: unable to read partition table" >&2
          exit 1
        fi
        partition_line=$(printf '%s\n' "$partition_dump" | awk -v dev="$image"1 '$1 == dev { print; exit }')
        if [ -z "$partition_line" ]; then
          echo "safe cptofs: partition 1 not found in partition table" >&2
          exit 1
        fi
        sector_size=$(printf '%s\n' "$partition_dump" | awk '/^sector-size:/ { print $2; exit }')
        sector_size="''${sector_size:-512}"
        start_sector=$(printf '%s\n' "$partition_line" | sed -n 's/.*start=[[:space:]]*\([0-9][0-9]*\).*/\1/p')
        size_sectors=$(printf '%s\n' "$partition_line" | sed -n 's/.*size=[[:space:]]*\([0-9][0-9]*\).*/\1/p')
        if [[ ! "$sector_size" =~ ^[0-9]+$ ]] || [[ ! "$start_sector" =~ ^[0-9]+$ ]] || [[ ! "$size_sectors" =~ ^[0-9]+$ ]]; then
          echo "safe cptofs: unable to parse partition 1 geometry" >&2
          exit 1
        fi
        offset=$((start_sector * sector_size))
        partition_size=$((size_sectors * sector_size))
        if (( offset <= 0 || partition_size <= 0 || offset % 4096 != 0 || partition_size % 4096 != 0 )); then
          echo "safe cptofs: partition 1 geometry is not 4096-byte aligned" >&2
          exit 1
        fi
        uuid=$(blkid -p -o value -s UUID --offset "$offset" "$image")
        label=$(blkid -p -o value -s LABEL --offset "$offset" "$image")
        fs_type=$(blkid -p -o value -s TYPE --offset "$offset" "$image")
        test -n "$uuid"
        test -n "$label"
        if [ "$fs_type" != "ext4" ]; then
          echo "safe cptofs: partition 1 filesystem is '$fs_type', expected ext4" >&2
          exit 1
        fi
        blocks=$((partition_size / 4096))
        truncate -s "$((blocks * 4096))" "$filesystem"
        # The replacement cptofs runs as the unprivileged build user, unlike
        # the stock image path that ends up with root-owned files.  mkfs.ext4
        # -d copies owner IDs from the staging tree, which would leave /nix
        # owned by the build UID and break systemd-tmpfiles and the Nix
        # daemon.  Normalize ownership under fakeroot before populating the
        # filesystem.
        ${final.fakeroot}/bin/fakeroot -- ${final.runtimeShell} -c '
          set -euo pipefail
          chown -R 0:0 "$1"
          mkfs.ext4 -b 4096 -F -L "$4" -U "$3" -d "$1" "$2" "$5"
        ' cptofs "$staging" "$filesystem" "$uuid" "$label" "$blocks"
        if ! e2fsck -fn "$filesystem" >/dev/null 2>&1; then
          echo "safe cptofs: generated ext4 filesystem failed integrity check" >&2
          exit 1
        fi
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
    ./options.nix
    (modulesPath + "/profiles/qemu-guest.nix")
    (modulesPath + "/virtualisation/proxmox-image.nix")
  ];

  nixpkgs.overlays = [ parallelImageBuildOverlay ];

  # GRUB's live installer resolves /nix/store and /boot through the sandbox's
  # bind mounts and drops the bind mount root when generating paths, producing
  # ($drive)/store/... and ($drive)//...  Normalize them back to the on-disk
  # paths after each install so a per-sandbox switch remains bootable.
  boot.loader.grub.extraInstallCommands = ''
    ${pkgs.gnused}/bin/sed -i -E \
      -e 's|\(([^)]*)\)/store/|(\1)/nix/store/|g' \
      -e 's|\(([^)]*)\)//|(\1)/boot/|g' \
      /boot/grub/grub.cfg
    if ${pkgs.gnugrep}/bin/grep -Eq '\([^)]*\)/(store/|/)' /boot/grub/grub.cfg; then
      echo "GRUB config contains unrewritten bind-root paths" >&2
      exit 1
    fi
    if ! ${pkgs.gnugrep}/bin/grep -q '/nix/store' /boot/grub/grub.cfg; then
      echo "GRUB config does not reference /nix/store" >&2
      exit 1
    fi
  '';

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
  # Fixed-size durable disk so /nix has room for full flake checks, local
  # nixos-rebuild runs, and several generations. The image is mostly empty and
  # stays thin on ZFS.
  virtualisation.diskSize = 65536; # 64 GiB, in MiB
  # Root is tmpfs and the durable image disk is fixed-size; the default
  # growpart boot unit would try to grow the nonexistent root block device.
  boot.growPartition = mkForce false;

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
    "d /persist 0710 root projects -"
    "d /persist/etc/ssh 0755 root root -"
    "d /persist/sandbox 0700 austin users -"
  ];

  users.groups.projects = { };
  users.users.austin.extraGroups = [ "projects" ];

  # The sandbox is disposable, so the agent may have passwordless sudo. The
  # VM boundary and the Proxmox template are the security controls, not
  # in-VM least privilege.
  security.sudo.wheelNeedsPassword = false;

  # Do not carry Austin's normal password hash into the sandbox. SSH key
  # authentication is independent of the hash; the Proxmox console gets a
  # recovery shell through autologin.
  users.users.austin.hashedPassword = mkForce null;
  users.users.austin.hashedPasswordFile = mkForce null;
  services.getty.autologinUser = "austin";

  # Keep the Rex personal server alive while the agent is logged out; the
  # interactive OpenCode TUI and the OpenCode server share Austin's state.
  users.users.austin.linger = true;

  # Controller-side nixos-rebuild pushes locally built closures over SSH as
  # austin. The daemon must trust that SSH user to accept unsigned store paths,
  # matching naphthalene's remote-build setup. The sandbox already grants
  # passwordless sudo, so this does not widen its trust boundary.
  nix.settings.trusted-users = [ "austin" ];

  # Sandbox clients: Monaco, Silver, and the iOS devices.
  users.users.austin.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEi5vWCZakanx3my3yk8XrGItqffYec/XKtLW+kbrlJ2 monaco"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPltIgPNj7bpMDFuKQUmx+ZzwDBHOHFqLFokTTEeoOsb silver"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHoANHywPMoqstT5RNJ/s1rd43C47Iw4gO6RRjLK7FLR bradley"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIm56by8poUWuitW20966Mjw+MiVowwtZQR39rbYASm1 halsey"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL5iqDoFpbUH1RmiCGLqfmXzjo1RBZePpZDXaF9bKF1Q nimitz"
  ];

  # Cloud-init only stages the per-clone bootstrap key on tmpfs. This
  # pre-sshd installer validates it and persists it to /persist if absent.
  # An existing persisted key is accepted only when it matches the staged
  # key; a mismatch fails closed instead of overwriting the host identity.
  # It validates the protected copy it publishes, cleans abandoned scratch
  # files on startup, and publishes atomically no-clobber so a key that appears
  # concurrently is likewise accepted only on an exact match.
  # sshd requires this unit, so a missing/invalid bootstrap cannot start sshd.
  systemd.services.sandbox-ssh-host-key = {
    description = "Install and verify persistent SSH host key from bootstrap";
    wantedBy = [ "multi-user.target" ];
    requiredBy = [ "sshd.service" ];
    before = [ "sshd.service" ];
    requires = [ "persist.mount" ];
    after = [
      "cloud-init.service"
      "persist.mount"
    ];
    path = [ pkgs.coreutils pkgs.openssh ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0077";
    };
    script = ''
      set -euo pipefail

      incoming="/run/sandbox-bootstrap/ssh_host_ed25519_key"
      persist_dir="/persist/etc/ssh"
      persist_key="$persist_dir/ssh_host_ed25519_key"
      tmp_key=""

      cleanup() {
        if [ -n "$tmp_key" ]; then
          rm -f -- "$tmp_key"
        fi
      }
      trap cleanup EXIT

      derive_pub() {
        local key="$1"
        local pub type b64 extra
        if ! pub=$(ssh-keygen -y -P "" -f "$key" 2>/dev/null); then
          return 1
        fi
        IFS=' ' read -r type b64 extra <<< "$pub" || true
        if [ "$type" != "ssh-ed25519" ] || [ -z "$b64" ]; then
          return 1
        fi
        printf '%s %s\n' "$type" "$b64"
      }

      reject_path() {
        local path="$1"
        if [ -L "$path" ] || { [ -e "$path" ] && [ ! -f "$path" ]; }; then
          echo "sandbox-ssh-host-key: refusing non-regular path: $path" >&2
          exit 1
        fi
      }

      if [ -L "$persist_dir" ] || { [ -e "$persist_dir" ] && [ ! -d "$persist_dir" ]; }; then
        echo "sandbox-ssh-host-key: invalid persistent SSH directory: $persist_dir" >&2
        exit 1
      fi

      # Remove private-key scratch left by an interrupted installer (SIGKILL or
      # power loss) before starting a new install or key rotation.
      if [ -d "$persist_dir" ]; then
        for scratch in "$persist_dir"/.ssh_host_ed25519_key.*; do
          [ -e "$scratch" ] || [ -L "$scratch" ] || continue
          if [ -L "$scratch" ] || [ ! -f "$scratch" ]; then
            echo "sandbox-ssh-host-key: refusing unexpected scratch path: $scratch" >&2
            exit 1
          fi
          rm -f -- "$scratch"
        done
      fi

      reject_path "$incoming"
      reject_path "$persist_key"

      persisted_pub=""
      if [ -e "$persist_key" ]; then
        persisted_pub=$(derive_pub "$persist_key" || true)
        if [ -z "$persisted_pub" ]; then
          echo "sandbox-ssh-host-key: existing persisted host key is invalid" >&2
          exit 1
        fi
      fi

      if [ -e "$incoming" ]; then
        install -d -m 0755 -o root -g root -- "$persist_dir"
        tmp_key=$(mktemp "$persist_dir/.ssh_host_ed25519_key.XXXXXX")
        install -m 0600 -o root -g root -- "$incoming" "$tmp_key"

        # Validate the exact protected copy that will be linked into place.
        staged_pub=$(derive_pub "$tmp_key" || true)
        if [ -z "$staged_pub" ]; then
          echo "sandbox-ssh-host-key: staged bootstrap host key is invalid" >&2
          exit 1
        fi

        if [ -n "$persisted_pub" ]; then
          if [ "$staged_pub" != "$persisted_pub" ]; then
            echo "sandbox-ssh-host-key: persisted host key does not match staged bootstrap key; refusing to overwrite" >&2
            exit 1
          fi
          chown root:root "$persist_key"
          chmod 0600 "$persist_key"
          rm -f -- "$incoming"
          echo "sandbox-ssh-host-key: persisted host key matches staged bootstrap key"
          exit 0
        fi

        if ln -T -- "$tmp_key" "$persist_key"; then
          rm -f -- "$tmp_key"
          tmp_key=""
          rm -f -- "$incoming"
          echo "sandbox-ssh-host-key: installed persistent host key from bootstrap"
          exit 0
        fi

        # Another writer may have published the destination after the earlier
        # check. Re-evaluate it and accept only an exact key match.
        reject_path "$persist_key"
        if [ ! -e "$persist_key" ]; then
          echo "sandbox-ssh-host-key: could not publish persistent host key" >&2
          exit 1
        fi
        published_pub=$(derive_pub "$persist_key" || true)
        if [ -z "$published_pub" ]; then
          echo "sandbox-ssh-host-key: published persistent host key is invalid" >&2
          exit 1
        fi
        if [ "$published_pub" != "$staged_pub" ]; then
          echo "sandbox-ssh-host-key: persistent host key changed and does not match staged bootstrap key; refusing to overwrite" >&2
          exit 1
        fi
        chown root:root "$persist_key"
        chmod 0600 "$persist_key"
        rm -f -- "$incoming"
        echo "sandbox-ssh-host-key: persisted host key matches staged bootstrap key"
        exit 0
      fi

      if [ -z "$persisted_pub" ]; then
        echo "sandbox-ssh-host-key: no persisted host key and no bootstrap host key staged" >&2
        exit 1
      fi

      chown root:root "$persist_key"
      chmod 0600 "$persist_key"
      echo "sandbox-ssh-host-key: using persisted host key"
    '';
  };

  services.openssh = {
    enable = true;
    openFirewall = false;
    # The sandbox-ssh-host-key unit installs/validates the per-clone ed25519
    # host key before sshd starts. Disable host-key generation so a failed
    # bootstrap cannot silently create a different host identity.
    generateHostKeys = false;
    hostKeys = [
      {
        type = "ed25519";
        path = "/persist/etc/ssh/ssh_host_ed25519_key";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "austin" ];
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
  home-manager.users.austin = mkForce ({ config, lib, ... }: {
    home = {
      username = "austin";
      homeDirectory = "/home/austin";
      stateVersion = "24.05";
    };

    # REX resolves lib/ and config/ relative to init.lua's path, so link the
    # pinned repo snapshot pieces beside init.lua. The runtime projects/
    # registry stays a writable directory outside the Nix store.
    xdg = {
      enable = true;
      configFile = {
        "rex/init.lua".source = "${rexConfig}/init.lua";
        "rex/lib".source = "${rexConfig}/lib";
        "rex/config".source = "${rexConfig}/config";
      };
    };
    programs = {
      home-manager.enable = true;
      zsh = {
        enable = true;
        autosuggestion.enable = true;
        syntaxHighlighting.enable = true;
        initContent = lib.mkAfter ''
          # Rex prepends its own CLI to PATH, but Nix rebuilds PATH in every shell.
          if [[ -n "''${REX_BIN_DIR:-}" ]]; then
            export PATH="$REX_BIN_DIR:$PATH"
          fi
        '';
      };
      bat.enable = true;
      rex.enable = true;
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
        } // lib.optionalAttrs (cfg.gitSshCommand != null) {
          # Per-sandbox configs select their deploy key through git-ssh.
          core.sshCommand = cfg.gitSshCommand;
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

    # Reload after the config symlink is in place. If no server is running,
    # the config will be read the next time Rex starts.
    home.activation.rexConfigReload = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      if [ -x ${lib.escapeShellArg "${config.programs.rex.package}/bin/rex"} ]; then
        ${lib.escapeShellArg "${config.programs.rex.package}/bin/rex"} config reload --autostart=false >/dev/null 2>&1 || true
      fi
    '';

    # Non-interactive SSH does not source the Home Manager profile, but Rex
    # checks ~/.local/bin explicitly for its CLI.
    home.file.".local/bin/rex".source =
      "${config.programs.rex.package}/bin/rex";
  });

  system.stateVersion = "26.05";
}
