# systems/darwin/default.nix
{ config
, pkgs
, lib
, inputs
, hackFixes
, ...
}:
let
  # Import our auto-discovery library
  autoDiscovery = import ../../lib/auto-discovery.nix { inherit lib; };

  # Get list of user directories
  usersDir = ../../users;

  # Get all user directories
  userDirs = map (user: usersDir + "/${user}")
    (autoDiscovery.discoverDirectories {
      basePath = usersDir;
    });

  # Discover and merge homebrew configurations
  # Probe both layouts: systems/ keeps modules directly, user trees nest
  # them under darwin/
  mergedHomebrewConfig = autoDiscovery.discoverAndMergeConfigs {
    directories = [ ./. ] ++ userDirs;
    filePaths = [ "homebrew.nix" "darwin/homebrew.nix" ];
    attributeName = "homebrew";
    importArgs = { inherit config pkgs lib; };
  };

  # Discover and merge system configurations
  mergedSystemDefaults = autoDiscovery.discoverAndMergeConfigs {
    directories = [ ./. ] ++ userDirs;
    filePaths = [ "system.nix" "darwin/system.nix" ];
    attributeName = "system";
    importArgs = { inherit config pkgs lib; };
    warnOnMissingAttr = true;
  };

  # Collect each Python module's site-packages as a separate PYTHONPATH entry.
  # We filter out the interpreter (python3) because its site-packages contains
  # sitecustomize.py and _sysconfigdata, which would override FreeCAD's conda
  # Python's sys.prefix/sys.executable and crash the app on startup.
  # Only packages with a pythonModule attribute are actual Python packages;
  # the interpreter itself lacks this attribute, so the filter excludes it.
  # Each individual package site-packages directory is clean (no sitecustomize.py).
  pyspacePkgs = builtins.filter (p: p ? pythonModule)
    (pkgs.python311Packages.requiredPythonModules [
      pkgs.python311Packages.pyspacemouse
    ]);

  # Install VaultConnect through LibreWolf's policy rather than the Home
  # Manager profile extensions directory: the browser's default uBlock policy
  # owns that directory and replaces the Home Manager symlink when it adds
  # uBlock. extraPrefs allows the unsigned XPI from the fork.
  vaultconnectXpi = inputs.vaultconnect.packages.${pkgs.stdenv.hostPlatform.system}.vaultconnect-xpi;
  librewolf = pkgs.librewolf.override {
    extraPolicies = {
      ExtensionSettings."${vaultconnectXpi.extid}" = {
        installation_mode = "normal_installed";
        install_url = "file://${vaultconnectXpi}/vaultconnect.xpi";
      };
    };
    extraPrefs = ''
      pref("xpinstall.signatures.required", false);
      pref("extensions.autoDisableScopes", 0);
    '';
  };
in
{
  # Import the apps modules and agenix configuration
  imports = [
    ./apps
    ./agenix.nix
    ./login-items.nix
    ./disable-background-services.nix
    ./printers.nix
  ];

  # any GUI apps must be added system-wide
  environment.systemPackages = [
    pkgs.firefox
    librewolf
    pkgs.neovide
  ];

  # Fix NIX_PATH for darwin systems
  nix.nixPath = [
    "nixpkgs=flake:nixpkgs"
  ];

  # Match nixbld GID across all Darwin systems
  ids.gids.nixbld = 350;

  # Allow unfree packages on Darwin systems
  nixpkgs.config.allowUnfree = true;

  # Apply Darwin-only overlays (contains .dylib paths and temporary package
  # fixes; NOT in overlays/default.nix which is used for Linux overlays only).
  nixpkgs.overlays = [
    (import ../../overlays/pyspacemouse.nix)
  ] ++ hackFixes.darwin.overlays;

  warnings = hackFixes.darwin.warnings;

  # GUI-domain environment (PYTHONPATH + SSH_AUTH_SOCK) is provided via
  # nixdarwin.gui-environment LaunchAgent, bootstrapped into gui/<uid>/.
  # SSH_AUTH_SOCK points at rbw's stable agent symlink, created by rbw.nix.
  # See the system.activationScripts entry in the system mkMerge below.

  # Apply the merged Homebrew config directly
  homebrew = mergedHomebrewConfig;

  # Apply the merged System defaults with primaryUser
  system = lib.mkMerge [
    mergedSystemDefaults
    { primaryUser = "austin"; }
    {
      activationScripts.postActivation.text = lib.mkAfter ''
                # Write nixdarwin.gui-environment plist for GUI-domain environment variables
                GUI_USER="austin"
                GUI_DOMAIN="gui/$(id -u "$GUI_USER")"
                PLIST_DIR="/Users/$GUI_USER/Library/LaunchAgents"
                PLIST_PATH="$PLIST_DIR/nixdarwin.gui-environment"

                sudo --user="$GUI_USER" -- mkdir -p "$PLIST_DIR"

                sudo --user="$GUI_USER" -- tee "$PLIST_PATH" >/dev/null <<'PLIST_EOF'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>nixdarwin.gui-environment</string>
            <key>LimitLoadToSessionType</key>
            <string>Aqua</string>
            <key>EnvironmentVariables</key>
            <dict>
                <key>PYTHONPATH</key>
                <string>${lib.concatStringsSep ":" (map (pkg: "${pkg}/${pkgs.python311.sitePackages}") pyspacePkgs)}</string>
                <key>SSH_AUTH_SOCK</key>
                <string>/Users/austin/.ssh/rbw-agent.sock</string>
            </dict>
            <key>RunAtLoad</key>
            <true/>
        </dict>
        </plist>
        PLIST_EOF

                echo "Bootstrapping nixdarwin.gui-environment into $GUI_DOMAIN..." >&2
                launchctl bootstrap "$GUI_DOMAIN" "$PLIST_PATH" 2>/dev/null || true

                # Finder may still have its previous preferences loaded after
                # nix-darwin writes system.defaults. Refresh it afterwards.
                /usr/bin/killall Finder 2>/dev/null || true
      '';
    }
  ];
}
