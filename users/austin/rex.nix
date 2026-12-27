# users/austin/rex.nix
#
# Installs the Rex CLI. On personal hosts the REX config is owned by the REX
# repo and deployed with its bin/deploy-config; sandboxes pin the repo as a
# flake input in machines/opencode/configuration.nix instead.
{ lib, rex ? null, rexSupported ? false, ... }:
let
  supported = rex != null && rexSupported;
in
lib.optionalAttrs supported {
  programs.rex.enable = true;

  programs.zsh.initContent = lib.mkAfter ''
    # Rex prepends its own CLI to PATH, but Nix rebuilds PATH in every shell.
    if [[ -n "''${REX_BIN_DIR:-}" ]]; then
      export PATH="$REX_BIN_DIR:$PATH"
    fi
  '';
}
