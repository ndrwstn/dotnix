# users/jessica/secrets.nix
# Secrets consumed by Jessica's system configuration.
{ config, pkgs, lib, ... }:

let
  workstation = builtins.elem (config._astn.machine.role or "") [ "desktop" "laptop" ];
  linuxWorkstation = workstation && !pkgs.stdenv.isDarwin;
in
{
  age.secrets = lib.mkIf linuxWorkstation {
    login-password-jessica = {
      file = ../../secrets/login/password-jessica.age;
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };
}
