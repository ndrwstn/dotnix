# machines/monaco/configuration.nix
{ config
, lib
, pkgs
, ...
}: {
  # Import secrets configuration
  imports = [
    ./secrets.nix
  ];
  # Increase download-buffer to 2GB
  # Monaco has 64GB shared RAM.
  nix.settings.download-buffer-size = 2000000000;

  # Native aarch64-linux builder for the iPad target. The stock builder guest
  # is substitutable from cache.nixos.org; only the host-side VM runner is
  # built on the first switch.
  nix.linux-builder = {
    enable = true;
    ephemeral = false;
    protocol = "ssh";
    systems = [ "aarch64-linux" ];
    # The local build-machine entry defaults maxJobs to virtualisation.cores
    # (8); cap it so the Mac cannot open every builder slot on its own.
    maxJobs = 1;
    # The guest has no usable /dev/kvm: QEMU 10.2.4 predates HVF nested
    # virtualization, and the VM is not started with virtualization=on.
    supportedFeatures = [ "benchmark" "big-parallel" ];
    config = {
      virtualisation = {
        cores = 8;
        # Fail rather than silently falling back to TCG emulation.
        qemu.forceAccel = true;
        # Publish the guest SSH on the LAN interface instead of the profile's
        # localhost bind. The shared client key is still required.
        forwardPorts = lib.mkForce [
          {
            from = "host";
            guest.port = 22;
            host.address = "10.1.10.21";
            host.port = 31022;
          }
        ];
        # Builder-profile sizing knobs (MiB). Do not set
        # virtualisation.memorySize/diskSize directly; the profile defines
        # those and the module system reports a conflict.
        darwin-builder = {
          memorySize = 16384;
          diskSize = 40960;
          # Start GC before the 40 GiB image fills.
          min-free = 5 * 1024 * 1024 * 1024;
          max-free = 15 * 1024 * 1024 * 1024;
        };
      };
      nix.settings = {
        # Legacy serve runs one derivation per connection; cores is the
        # authoritative per-build thread count.
        cores = 4;
        # Do not advertise capabilities the guest lacks. The NixOS default
        # adds kvm/nixos-test, which this VM cannot provide.
        system-features = lib.mkForce [
          "benchmark"
          "big-parallel"
          "gccarch-armv8-a"
        ];
      };
      # Builds execute under the guest's nix-daemon, not the SSH session.
      systemd.services.nix-daemon.serviceConfig = {
        MemoryHigh = "12G";
        MemoryMax = "13G";
        CPUQuota = "700%";
      };
      # Shared client key, already provisioned on Monaco, Silver, and Siberia.
      users.users.builder.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFPyjU+CecRY5sWljr6NFDCMCrG+WyFMxeVQQRtFiZ5i nixbuilder-client"
      ];
    };
  };

  # Define hostname
  networking.hostName = "Monaco";

  _astn.presets = {
    graphics.enable = true;
    maker.enable = true;
    recording.enable = true;
    office.enable = true;
  };

  # System packages
  environment = {
    systemPath = [
      "/opt/homebrew/bin"
      "/opt/homebrew/sbin"
    ];
    systemPackages = with pkgs; [
      coreutils
      gnused
      blueutil
      switchaudio-osx
      #      spacenavd # <- future spacenav support?
    ];
  };

  llm = {
    enable = true;
    llamaCpp.enable = true;
    mlxLm.enable = true;
    lmStudio.enable = true;
  };

  # homebrew
  homebrew.brews = [
    "m1ddc"
  ];

  # Enable SSH daemon with agent forwarding
  services.openssh = {
    enable = true;
    extraConfig = ''
      AllowAgentForwarding yes
    '';
  };

  # Set nix-darwin state version
  system.stateVersion = 4;
}
