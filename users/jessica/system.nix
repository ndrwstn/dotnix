# users/jessica/system.nix
# System-level account declaration for Jessica.
{ pkgs, lib, config, ... }:
{
  imports = [ ./secrets.nix ];

  users.users.jessica = {
    description = "Jessica Hirschhorn";
    home =
      if pkgs.stdenv.hostPlatform.isDarwin
      then "/Users/jessica"
      else "/home/jessica";
  } // lib.optionalAttrs (!pkgs.stdenv.hostPlatform.isDarwin) {
    isNormalUser = true;
    extraGroups = [ "networkmanager" ];
  } // lib.optionalAttrs (config.age.secrets ? login-password-jessica) {
    hashedPasswordFile = config.age.secrets.login-password-jessica.path;
  };
}
