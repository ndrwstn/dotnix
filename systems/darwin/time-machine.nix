# systems/darwin/time-machine.nix
{ config
, lib
, ...
}:
let
  home = "/Users/${config.system.primaryUser}";

  # Rebuildable or bulky paths that should not consume Time Machine space.
  exclusionPaths = [
    "/Applications"
    "/Applications/Nix Apps"
    "${home}/.cache"
    "${home}/.npm"
    "${home}/.rustup"
    "${home}/.local/share/pnpm"
    "${home}/.local/share/opencode"
    "${home}/.local/state/opencode"
    "${home}/Library/Application Support/Steam/steamapps"
    "${home}/Library/Application Support/Autodesk/webdeploy"
    "${home}/Library/Application Support/MacWhisper/models"
  ];
in
{
  # Time Machine exclusions live in macOS preferences, not the Nix store, so
  # this is convergence only: removing a path here does not unexclude it.
  # Use `sudo tmutil removeexclusion -p <path>` to undo an exclusion.
  #
  # Fixed-path exclusions (-p) survive directory recreation, such as
  # nix-darwin rebuilding /Applications/Nix Apps or apps recreating caches.
  #
  # `addexclusion -p` needs root and Full Disk Access for the responsible
  # process (e.g. the terminal running darwin-rebuild). Failures are warned
  # rather than aborting activation so SSH/headless rebuilds still work.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    tmutil_paths=(
      ${lib.concatMapStringsSep "\n  " (path: lib.escapeShellArg path) exclusionPaths}
    )
    tmutil_failed=()

    for path in "''${tmutil_paths[@]}"; do
      if [ ! -e "$path" ]; then
        continue
      fi

      if [[ "$(/usr/bin/tmutil isexcluded "$path" 2>/dev/null || true)" == *"[Excluded]"* ]]; then
        continue
      fi

      if ! /usr/bin/tmutil addexclusion -p "$path"; then
        tmutil_failed+=("$path")
      fi
    done

    if [[ ''${#tmutil_failed[@]} -gt 0 ]]; then
      echo "Warning: failed to exclude these paths from Time Machine:" >&2
      printf '  %s\n' "''${tmutil_failed[@]}" >&2
      echo "Grant Full Disk Access to the terminal running darwin-rebuild and re-run it." >&2
    fi
  '';
}
