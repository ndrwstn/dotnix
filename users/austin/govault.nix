# users/austin/govault.nix
#
# GoVault desktop client + gv CLI from the ndrwstn/govault fork.
#
# Installed on supported systems only: the govault flake does not support
# x86_64-darwin (plutonium). On NixOS workstations GoVault's desktop app uses
# the freedesktop Secret Service from gnome-keyring; GCR's SSH agent remains
# disabled so rbw keeps SSH_AUTH_SOCK.
#
# The desktop app and gv keep separate sign-in profiles; rbw remains the SSH
# agent. GoVault is ad-hoc signed on macOS, so Keychain may prompt again after
# each rebuild. First-time setup:
#   - app: choose self-hosted server https://vault.impetuo.us
#   - CLI: gv config server https://vault.impetuo.us
{ pkgs
, lib
, govault
, ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  enabled = builtins.hasAttr system govault.packages;
in
{
  home.packages = lib.mkIf enabled [
    govault.packages.${system}.govault
  ];
}
# vim: set tabstop=2 softtabstop=2 shiftwidth=2 expandtab
