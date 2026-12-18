# users/austin/system.nix
# System-level account declaration for Austin.
{ pkgs, lib, config, ... }:
{
  # The secret module is always composed with Austin's system account, but its
  # payload declarations are role-gated inside users/austin/secrets.nix.
  imports = [ ./secrets.nix ];

  programs.zsh.enable = true;

  users.users.austin = {
    description = "Andrew Austin";
    shell = pkgs.zsh;
  } // lib.optionalAttrs (!pkgs.stdenv.hostPlatform.isDarwin) {
    isNormalUser = true;
    extraGroups = [ "networkmanager" "wheel" "plugdev" ];
    home = "/home/austin";
  } // lib.optionalAttrs (config.age.secrets ? login-password-austin) {
    hashedPasswordFile = config.age.secrets.login-password-austin.path;
  } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    home = "/Users/austin";
  };
}
