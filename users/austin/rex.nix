# users/austin/rex.nix
#
# Installs the Rex CLI and a generic, TV-facing action. Project metadata and
# layouts stay in TV; this module deliberately contains no workspace paths.
{ config, pkgs, lib, rex ? null, rexSupported ? false, sandboxHosts ? [ ], ... }:
let
  supported = rex != null && rexSupported;

  rexHostBlocks = lib.concatMapStrings
    (host: ''
      rex.host({
        label = "${host.name}",
        endpoint = "ssh://austin@${host.name}.impetuo.us",
      })

    '')
    (builtins.filter (host: host.access.rex or false) sandboxHosts);

  rexConfig = pkgs.writeText "rex-init.lua"
    (rexHostBlocks + builtins.readFile ./rex/init.lua);

  # Prefer the CLI bundled with the macOS app so config reloads target the
  # server that is actually running. On Linux use the packaged CLI.
  rexCli =
    if pkgs.stdenv.hostPlatform.isDarwin
    then
      "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
    else
      "${config.programs.rex.package}/bin/rex";
in
lib.optionalAttrs supported {
  programs.rex = {
    enable = true;
    config = rexConfig;
  };

  programs.zsh.initContent = lib.mkAfter ''
    # Rex prepends its own CLI to PATH, but Nix rebuilds PATH in every shell.
    if [[ -n "''${REX_BIN_DIR:-}" ]]; then
      export PATH="$REX_BIN_DIR:$PATH"
    fi
  '';

  # Reload after the config symlink is in place. If no server is running,
  # the config will be read the next time Rex starts.
  home.activation.rexConfigReload = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    if [ -x ${lib.escapeShellArg rexCli} ]; then
      ${lib.escapeShellArg rexCli} config reload --autostart=false >/dev/null 2>&1 || true
    fi
  '';
}
