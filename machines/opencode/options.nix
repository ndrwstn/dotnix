# Template-local option kept in a separate module so the template's main
# module can continue to use shorthand configuration attributes.
{ lib, ... }:
{
  options.opencodeTemplate.gitSshCommand = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = ''
      Optional core.sshCommand override for the template's Home Manager git
      configuration. Set this only on per-sandbox configurations that install
      the sandbox git-ssh wrapper; the generic template leaves it unset.
    '';
  };
}
