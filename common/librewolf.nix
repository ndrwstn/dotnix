# common/librewolf.nix
#
# Apply the shared LibreWolf extension policy to pkgs.librewolf on every
# system. An overlay keeps the policy attached wherever LibreWolf is installed:
# system-wide on Darwin and through home.packages on NixOS.
{ inputs, ... }:
{
  nixpkgs.overlays = [
    (_final: prev: {
      librewolf = prev.librewolf.override {
        extraPolicies = import ../lib/librewolf-extensions.nix {
          pkgs = prev;
          inherit (inputs) vaultconnect redirector;
        };
        extraPrefs = ''
          pref("xpinstall.signatures.required", false);
          pref("extensions.autoDisableScopes", 0);
        '';
      };
    })
  ];
}
