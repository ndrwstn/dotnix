# users/austin/nixvim/ltex-ls-plus-fork.nix
#
# Personal LTeX+ fork pinned to a published release asset. See
# LTEX_PLUS_FORK.md for rationale, update steps, and how to return to stock.
{ pkgs }:
pkgs.ltex-ls-plus.overrideAttrs (_: {
  version = "19.0.1-alpha.ndrwstn.1";

  src = pkgs.fetchurl {
    url = "https://github.com/ndrwstn/ltex-ls-plus/releases/download/19.0.1-alpha.ndrwstn.1/ltex-ls-plus-19.0.1-alpha.tar.gz";
    hash = "sha256-xFUvTKIz/rzwS8F7wG50E3ecmU87k0ZMzd/+oPDQuRI=";
  };
})
