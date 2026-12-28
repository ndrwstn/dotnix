# Minimal Home Manager profile for virtual/server-like systems.
{ config, pkgs, lib, hostName ? "unknown", ... }:
{
  imports = [ ./ssh.nix ];

  home = {
    username = "austin";
    homeDirectory = "/home/austin";
    stateVersion = "24.05";
  };

  xdg.enable = true;

  # Redirector's default browser auto-detection reads
  # programs.firefox.enable while defining programs.*, which recurses when
  # no browser is configured. No browser is enabled in this profile.
  redirector.browsers = [ ];

  programs = {
    home-manager.enable = true;

    zsh = {
      enable = true;
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;
    };
  };
}
