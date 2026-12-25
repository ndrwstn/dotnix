# users/austin/govault.nix
#
# GoVault desktop client + gv CLI from the ndrwstn/govault fork.
#
# Installed only on monaco for now: GoVault's Linux desktop app requires a
# freedesktop Secret Service provider, while the NixOS workstations disable
# gnome-keyring to keep rbw's SSH agent socket. The govault flake also does
# not support x86_64-darwin (plutonium).
#
# The desktop app and gv keep separate sign-in profiles; rbw remains the SSH
# agent. GoVault is ad-hoc signed, so macOS Keychain may prompt again after
# each rebuild. First-time setup:
#   - app: choose self-hosted server https://vault.impetuo.us
#   - CLI: gv config server https://vault.impetuo.us
{ pkgs
, lib
, hostName ? "unknown"
, govault
, ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  enabled = hostName == "monaco" && builtins.hasAttr system govault.packages;
in
{
  home.packages = lib.mkIf enabled [
    govault.packages.${system}.govault
  ];
}
# vim: set tabstop=2 softtabstop=2 shiftwidth=2 expandtab
