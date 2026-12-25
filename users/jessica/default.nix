# users/jessica/default.nix
{ config, pkgs, unstable, lib, ... }:

{
  home.username = "jessica";
  home.homeDirectory =
    if pkgs.stdenv.isDarwin
    then "/Users/jessica"
    else "/home/jessica";

  # Basic configuration
  home.stateVersion = "24.05";

  # Enable XDG
  xdg.enable = true;

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;

  # Nix Firefox is not Mozilla-signed, and macOS 27 App Data Protection denies
  # it access to ~/Library/Application Support/Firefox. Home Manager wraps
  # Firefox per user with a separate, unprotected app-data directory.
  programs.firefox.enable = pkgs.stdenv.isDarwin;
  programs.firefox.configPath =
    lib.mkIf pkgs.stdenv.isDarwin "Library/Application Support/org.nixos.firefox";

  # Common packages across all systems
  home.packages = with pkgs; [
    # _1password-gui
    # libreoffice-qt6-fresh
    # teams-for-linux
    # vlc
  ];

}
# vim: set tabstop=2 softtabstop=2 shiftwidth=2 expandtab 
