# machines/silver/configuration.nix
{ config
, autopkgs
, pkgs
, ...
}: {
  imports = [
    ./secrets.nix
  ];

  _astn.presets = {
    gui.enable = true;
    graphics.enable = true;
    maker.enable = true;
    recording.enable = true;
    office.enable = true;
    radio.enable = true;
  };

  # Increase download-buffer to 1GB
  # Rebuilds on Silver should be an exclusive activity
  nix.settings.download-buffer-size = 1000000000;

  # Use new OpenGL renderer on old MacBook Pro
  environment.variables = {
    GSK_RENDERER = "ngl";
  };
  # Use the systemd-boot EFI boot loader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Define hostname
  networking.hostName = "Silver";

  # Laptop lid behavior: suspend-then-hibernate, ignore when docked
  # This saves battery by hibernating after 30 minutes if left closed.
  # On external power: same behavior (in case it's unplugged while closed).
  # Docked: lid close does nothing (for external monitor use).
  services.logind.settings.Login = {
    HandleLidSwitch = "suspend-then-hibernate";
    HandleLidSwitchExternalPower = "suspend-then-hibernate";
    HandleLidSwitchDocked = "ignore";
    HandlePowerKey = "suspend";
  };

  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  # Allow the Austin user service to access Logitech HID++ devices.  The
  # package keeps the upstream rule under share/cleverswitch/udev so it can be
  # reused by non-NixOS users as well.  Route it through services.udev so it
  # lands in the merged rules.d derivation (environment.etc cannot add files
  # under the rules.d symlink); the 99-local filename ordering is fine here.
  #
  # The upstream rule only grants access through TAG+="uaccess", which logind
  # applies to the user of an active local seat.  The user service can start
  # before the graphical login exists (e.g. from an SSH session), so also
  # grant persistent cleverswitch group access.  udev requires a system group
  # (GID below 1000) for device-node ownership; `plugdev` is a normal group
  # (GID 1000) and triggers a deprecation warning.
  users.groups.cleverswitch.gid = 984;
  services.udev.extraRules = ''
    ${builtins.readFile "${autopkgs.cleverswitch}/share/cleverswitch/udev/42-cleverswitch.rules"}

    # HID++ over hidraw
    SUBSYSTEM=="hidraw", ATTRS{idVendor}=="046d", MODE="0660", GROUP="cleverswitch"
    SUBSYSTEM=="hidraw", KERNELS=="0005:046D:*", MODE="0660", GROUP="cleverswitch"

    # Keyboard/mouse input nodes for swipe and edge switching
    SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="046d", MODE="0660", GROUP="cleverswitch"
    SUBSYSTEM=="input", KERNEL=="event*", KERNELS=="0005:046D:*", MODE="0660", GROUP="cleverswitch"
    SUBSYSTEM=="input", KERNEL=="event*", ATTRS{id/vendor}=="046d", MODE="0660", GROUP="cleverswitch"
  '';

  # Enable webcam support
  hardware.facetimehd.enable = true;

  # Docker configuration
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;

    # Use NixOS auto-prune (correct syntax)
    autoPrune = {
      enable = true;
      dates = "daily";
    };

    # Valid daemon settings only
    daemon.settings = {
      log-driver = "journald";
      storage-driver = "overlay2";
    };
  };

  # Add austin to docker group for Docker access and cleverswitch for udev
  # access to Logitech HID++ devices
  users.users.austin.extraGroups = [ "docker" "cleverswitch" ];

  # Docker Compose support
  environment.systemPackages = with pkgs; [
    docker-compose
  ];

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It's perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  system.stateVersion = "24.05";

  # ACPI wake source fix for MacBookPro11,1
  # Disables XHC1 (USB 3.0) and LID0 (lid sensor) wake triggers to prevent
  # the spurious 36-38 second immediate wake bug, allowing S3 deep sleep.
  # Without LID0 as a wake source, the lid alone won't wake the machine;
  # open the lid first, then press the power button to wake.
  systemd.services.fix-suspend-wake = {
    description = "Disable spurious ACPI wake sources for MacBookPro11,1";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-modules-load.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      echo "XHC1" > /proc/acpi/wakeup
      echo "LID0" > /proc/acpi/wakeup
    '';
  };

  # Kernel parameters for Mac hardware firmware compatibility
  boot.kernelParams = [ "acpi_osi=Darwin" ];

  # Hibernate configuration
  security.protectKernelImage = false;
  boot.resumeDevice = "/dev/disk/by-uuid/32d31193-f0e9-4a15-8ae4-fa7b35f543d5";

  # Suspend then hibernate after 30 minutes
  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "1800";
  };

  # Post-resume WiFi module reload
  # If WiFi drops after suspend/resume (known issue with broadcom_sta/wl),
  # uncomment the block below to force-reload the module on every resume.
  # powerManagement.resumeCommands = ''
  #   ${pkgs.kmod}/bin/modprobe -r wl || true
  #   sleep 1
  #   ${pkgs.kmod}/bin/modprobe wl || true
  # '';
}
