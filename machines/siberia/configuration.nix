# machines/siberia/configuration.nix
{ config
, lib
, pkgs
, unstable
, ...
}: {
  imports = [
    ./secrets.nix
  ];
  _astn.machine.windowManagers = [ "hyprland" "i3" ];
  _astn.presets = {
    graphics.enable = false;
    maker.enable = false;
    recording.enable = false;
    office.enable = false;
    radio.enable = false;
  };

  # Enable Bluetooth support
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  features.airplay = {
    trustedInterface = "enp4s0f0";
    trustedSourceCidrs = [
      "10.0.10.0/24"
      # "10.1.90.0/24" # IoT VLAN 90 — enable when AirPlay clients live there
    ];
  };

  # Increase download-buffer to 1GB
  # Rebuilds on Siberia should be an exclusive activity
  nix.settings.download-buffer-size = 1000000000;

  # Use new OpenGL renderer on old MacBook Pro
  environment.variables = {
    GSK_RENDERER = "ngl";
  };
  # Use the systemd-boot EFI boot loader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Define hostname
  networking.hostName = "Siberia";

  # Enable webcam support
  hardware.facetimehd.enable = true;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It's perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  system.stateVersion = "25.05";
}
