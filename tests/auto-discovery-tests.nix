# tests/auto-discovery-tests.nix
{ pkgs ? import <nixpkgs> { } }:

let
  lib = pkgs.lib;
  autoDiscovery = import ../lib/auto-discovery.nix { inherit lib; };

  discoveryTree = pkgs.runCommand "auto-discovery-test-tree" { } ''
    mkdir -p $out/dir1 $out/dir2 $out/dir3 $out/excluded
    echo '{ test = true; }' > $out/dir1/test.nix
    echo '{ test = true; }' > $out/dir2/test.nix
    echo '{ test = true; }' > $out/dir3/other.nix
    echo '{ test = true; }' > $out/excluded/test.nix
    echo 'not a directory' > $out/file1
    ln -s dir1 $out/link1
  '';

  discoveredDirs = autoDiscovery.discoverDirectories {
    basePath = discoveryTree;
    excludeNames = [ "excluded" ];
    filterPredicate = dir: builtins.pathExists (dir + "/test.nix");
  };
  expectedDirs = [ "dir1" "dir2" ];

  configDirA = pkgs.runCommand "auto-discovery-config-a" { } ''
    mkdir -p $out
    cat > $out/config.nix <<'EOF'
    { ... }: { cfg = { fromA = true; }; }
    EOF
    cat > $out/default.nix <<'EOF'
    { ... }: { cfg = { fromDefault = true; }; }
    EOF
  '';

  configDirB = pkgs.runCommand "auto-discovery-config-b" { } ''
    mkdir -p $out
    cat > $out/config.nix <<'EOF'
    { ... }: { cfg = { fromB = true; }; }
    EOF
  '';

  configDirC = pkgs.runCommand "auto-discovery-config-c" { } ''
    mkdir -p $out
  '';

  mergedConfig = autoDiscovery.discoverAndMergeConfigs {
    directories = [ configDirA configDirB configDirC ];
    filePaths = [ "config.nix" "default.nix" ];
    attributeName = "cfg";
    importArgs = { };
    warnOnMissingAttr = false;
  };

  evaluatedConfig = (lib.evalModules {
    modules = [
      {
        options.cfg = lib.mkOption {
          type = lib.types.attrsOf lib.types.bool;
          default = { };
        };
      }
      ({ ... }: { cfg = mergedConfig; })
    ];
  }).config.cfg;

  expectedConfig = {
    fromA = true;
    fromB = true;
    fromDefault = true;
  };
in
pkgs.runCommand "auto-discovery-test-results" { } ''
  if [ '${builtins.toJSON discoveredDirs}' != '${builtins.toJSON expectedDirs}' ]; then
    echo "Test failed: discoverDirectories" >&2
    echo "Expected: ${builtins.toJSON expectedDirs}" >&2
    echo "Got: ${builtins.toJSON discoveredDirs}" >&2
    exit 1
  fi

  if [ '${builtins.toJSON evaluatedConfig}' != '${builtins.toJSON expectedConfig}' ]; then
    echo "Test failed: discoverAndMergeConfigs" >&2
    echo "Expected: ${builtins.toJSON expectedConfig}" >&2
    echo "Got: ${builtins.toJSON evaluatedConfig}" >&2
    exit 1
  fi

  echo "All auto-discovery tests passed!" > "$out"
''
