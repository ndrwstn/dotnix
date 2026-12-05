# users/austin/librewolf.nix
#
# VaultConnect browser extension for LibreWolf, built from the fork's flake.
# LibreWolf itself stays system-wide (package = null); Home Manager only
# manages the profile, the extension, its managed settings and the signature
# preference the unsigned build needs.
{ config
, pkgs
, lib
, vaultconnect
, ...
}:
lib.mkIf pkgs.stdenv.isDarwin {
  programs.librewolf = {
    enable = true;
    package = null;
    profiles.default = {
      # The system-wide LibreWolf policy installs VaultConnect; the Home
      # Manager profile extensions directory would be replaced by the
      # browser's default uBlock policy.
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
