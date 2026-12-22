# machines/monaco/configuration.nix
{ config
, pkgs
, inputs
, ...
}: {
  # Import secrets configuration
  imports = [
    ./secrets.nix
  ];
  # Increase download-buffer to 2GB
  # Monaco has 64GB shared RAM.
  nix.settings.download-buffer-size = 2000000000;

  # Define hostname
  networking.hostName = "Monaco";

  _astn.presets = {
    graphics.enable = true;
    maker.enable = true;
    recording.enable = true;
    office.enable = true;
  };

  # Essential LaTeX fonts from the private nixfonts flake.
  fonts.packages = with inputs.nixfonts.packages.${pkgs.stdenv.hostPlatform.system}; [
    mbtype-equity-a
    mbtype-equity-a-caps
    mbtype-equity-a-tab
    mbtype-concourse-4-tab
    mbtype-triplicate-a
    mbtype-triplicate-b
    times-new-roman
  ];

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
