# systems/nixos/default.nix
# NixOS platform plumbing shared by all NixOS roles.
{ lib, ... }:
{
  imports = [
    ./agenix.nix
  ];

  # OpenCode Browse is available to sandbox (virtual) and workstation hosts
  # regardless of whether the workstation overlay set is loaded.
  nixpkgs.overlays = [
    (import ../../overlays/opencode-browse.nix)
  ];

  # ETM variants first (preferred). The non-ETM variants are for clients that
  # only implement hmac-sha2-256, e.g. the iOS SSH libraries Rex uses.
  services.openssh.settings.Macs = lib.mkDefault [
    "hmac-sha2-512-etm@openssh.com"
    "hmac-sha2-256-etm@openssh.com"
    "umac-128-etm@openssh.com"
    "hmac-sha2-512"
    "hmac-sha2-256"
  ];
}
