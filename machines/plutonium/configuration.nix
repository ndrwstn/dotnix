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
  # nixos-hardware apple-t2 provides: intel_iommu=on, iommu=pt, pm_async=off
  # We add:
  #   pcie_ports=compat                 — Thunderbolt stability (was in the module
  #                                       but removed on Jun 22; kept for safety)
  #   brcmfmac.feature_disable=0x82000  — WiFi wpa_supplicant regression workaround
  #   module_blacklist=amdgpu           — blacklist dGPU by default (see specialisation)
  boot.kernelParams = [
    "pcie_ports=compat"
    "brcmfmac.feature_disable=0x82000"
    "module_blacklist=amdgpu"
  ];

  # ── GPU specialisation ─────────────────────────────────
  # Default boot: Intel iGPU only (amdgpu blacklisted above).
  # The "amdgpu" specialisation removes the blacklist so the AMD dGPU
  # loads for external display support. Select at the systemd-boot menu.
  # Reboot required to switch profiles.
  #
  # As of July 2026, the T2 kernel includes patch 6001
  # (drm-amd-pm-Fix-boot-problems-in-5300) which hardcodes SMU feature
  # masks for Radeon Pro 5300M. If the dGPU specialisation is stable
  # after testing, consider dropping the blacklist and using PRIME
  # offloading instead of requiring a reboot to switch.
  specialisation.amdgpu.configuration = {
    boot.kernelParams = lib.mkForce [
      "pcie_ports=compat"
      "brcmfmac.feature_disable=0x82000"
    ];
  };

  # ── T2 hardware ────────────────────────────────────────
  # The nixos-hardware apple-t2 module (imported above) enables:
  #   - Patched T2 kernel (apple-bce, apple-ibridge, audio)
  #   - apple-bce in initrd (keyboard for LUKS)
  #   - PipeWire with T2 audio config
  #   - Kernel params: intel_iommu=on, iommu=pt, pm_async=off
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

  # ── T2 suspend workaround ─────────────────────────────
  # S3 suspend has been broken since the macOS Sonoma firmware update.
  # Unloading apple_bce before suspend and reloading after resume
  # prevents the T2 chip from hanging on suspend.
  # See: https://wiki.t2linux.org/guides/postinstall/
  environment.etc."systemd/system-sleep/t2-suspend" = {
    text = ''
      #!/bin/sh
      case $1 in
        pre)
          ${pkgs.kmod}/bin/modprobe -r apple_bce 2>/dev/null || true
          ;;
        post)
          ${pkgs.kmod}/bin/modprobe apple_bce 2>/dev/null || true
          ;;
      esac
    '';
    mode = "0755";
  };

  # ── Nix settings ───────────────────────────────────────
  nix.settings.download-buffer-size = 1000000000;

  system.stateVersion = "25.05";
}
