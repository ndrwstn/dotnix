# users/austin/librewolf.nix
#
# LibreWolf profile shared by all systems. The package is configured by
# common/librewolf.nix (VaultConnect, RECAP and the unsigned-extension prefs);
# Home Manager only manages the profile and VaultConnect's managed settings.
{ lib, ... }:
{
  programs.librewolf = {
    enable = true;
    package = null;
    profiles.default = {
      # The package policy installs VaultConnect; the Home Manager profile
      # extensions directory would be replaced by the browser's default uBlock
      # policy.
      extensions.packages = lib.mkForce [ ];
      settings = {
        "xpinstall.signatures.required" = false;
        "extensions.autoDisableScopes" = 0;
      };
    };
  };

  vaultconnect = {
    install = true;
    managed = {
      server = "https://vault.impetuo.us";
      email = "austin@impetuo.us";
    };
  };
}
