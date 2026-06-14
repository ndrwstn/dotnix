# machines/plutonium/configuration.nix
# Plutonium — MacBook Pro 16" 2019 (MacBookPro16,1) with Apple T2
{ config
, pkgs
, lib
, inputs
, ...
}:
{
  imports = [
    ./secrets.nix
    ./hardware-configuration.nix
    # T2 hardware support (patched kernel, apple-bce, audio, firmware, kernel params)
    inputs.nixos-hardware.nixosModules.apple-t2
  ];

  # Machine metadata (used by flake.nix, does not affect system configuration)
  _astn.machineSystem = "x86_64-linux";
  _astn.machine.windowManagers = [ "gnome" "hyprland" ];

  _astn.presets = {
    graphics.enable = false;
    maker.enable = false;
    recording.enable = false;
    office.enable = true;
    radio.enable = false;
  };

  # ── Bootloader ─────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ── T2 kernel parameters ───────────────────────────────
  # nixos-hardware apple-t2 provides: intel_iommu=on, iommu=pt, pcie_ports=compat
  # We add:
  #   pm_async=off                      — required for T2 stability
  #   brcmfmac.feature_disable=0x82000  — WiFi wpa_supplicant regression workaround
  #   module_blacklist=amdgpu           — blacklist dGPU by default (see specialisation)
  boot.kernelParams = [
    "pm_async=off"
    "brcmfmac.feature_disable=0x82000"
    "module_blacklist=amdgpu"
  ];

  # ── GPU specialisation ─────────────────────────────────
  # Default boot: Intel iGPU only (amdgpu blacklisted above).
  # The "amdgpu" specialisation removes the blacklist so the AMD dGPU
  # loads for external display support. Select at the systemd-boot menu.
  # Reboot required to switch profiles.
  specialisation.amdgpu.configuration = {
    boot.kernelParams = lib.mkForce [
      "pm_async=off"
      "brcmfmac.feature_disable=0x82000"
    ];
  };

  # ── T2 hardware ────────────────────────────────────────
  # The nixos-hardware apple-t2 module (imported above) enables:
  #   - Patched T2 kernel (apple-bce, apple-ibridge, audio)
  #   - apple-bce in initrd (keyboard for LUKS)
  #   - PipeWire with T2 audio config
  #   - Kernel params: pcie_ports=compat, intel_iommu=on, iommu=pt
  hardware.apple-t2 = {
    kernelChannel = "stable";
    firmware = {
      enable = true;
      version = "sonoma";
    };
  };

  # Touch Bar support (tiny-dfr, upstream nixpkgs module)
  hardware.apple.touchBar.enable = true;

  # ── Networking ─────────────────────────────────────────
  networking.hostName = "Plutonium";
  networking.networkmanager.enable = true;

  # Use iwd as WiFi backend (avoids wpa_supplicant 2.11 BCM4377 regression)
  networking.networkmanager.wifi.backend = "iwd";

  # ── Bluetooth ──────────────────────────────────────────
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  # ── Hibernate ──────────────────────────────────────────
  # 32GB RAM → 36GB swap for hibernate
  security.protectKernelImage = false;
  boot.resumeDevice = "/dev/disk/by-uuid/PLACEHOLDER_RESUME_UUID";

  services.logind.settings.Login = {
    HandleLidSwitch = "suspend-then-hibernate";
    HandleLidSwitchExternalPower = "suspend-then-hibernate";
    HandleLidSwitchDocked = "ignore";
    HandlePowerKey = "suspend";
  };

  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "1800";
  };

  # ── Nix settings ───────────────────────────────────────
  nix.settings.download-buffer-size = 1000000000;

  system.stateVersion = "25.05";
}
