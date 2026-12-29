# users/austin/darwin/default.nix
{ config
, pkgs
, lib
, autopkgs
, osConfig
, ...
}:
lib.mkMerge [
  # TODO: Flake architecture issue - darwin/default.nix is evaluated even on NixOS
  # systems, so we need this extra isDarwin check. This should be fixed at the flake
  # level so darwin-specific modules are never evaluated on non-Darwin systems.
  (lib.mkIf pkgs.stdenv.isDarwin
    (lib.mkMerge [
      (import ./group-container-prefs.nix { inherit config lib pkgs; })
      (import ./java-home.nix { inherit config lib pkgs; })
      (import ./printing-presets.nix { inherit config lib pkgs; })
      (import ./presets.nix { inherit config lib pkgs autopkgs osConfig; })
      (lib.mkIf (pkgs.stdenv.hostPlatform.system == "aarch64-darwin")
        (import ./apple-silicon.nix { inherit config lib pkgs autopkgs; }))

      # whisper.cpp with Metal acceleration (auto-enabled on aarch64-darwin).
      # Intel Macs deferred: CPU-only inference is too slow to be useful.
      # Future: remote inference via k8s OpenVINO cluster for Intel machines.
      {
        home.packages = with pkgs; [
          whisper-cpp
        ];
      }

      # Nix Firefox is not Mozilla-signed, and macOS 27 App Data Protection
      # denies it access to ~/Library/Application Support/Firefox. Home Manager
      # wraps Firefox per user with a separate, unprotected app-data directory.
      {
        programs.firefox = {
          enable = true;
          configPath = "Library/Application Support/org.nixos.firefox";
        };
      }

      # Locally written scripts live in ~/bin; prepend it so they win over the
      # Nix profile. Darwin-only to avoid adding a non-existent directory to
      # PATH on the NixOS hosts.
      {
        home.sessionPath = [ "$HOME/bin" ];
      }

      # Hex CLI shim. The `hex` binary lives inside the app bundle and the
      # Homebrew cask has no `binary` stanza, so it is not linked onto PATH.
      (lib.mkIf (pkgs.stdenv.hostPlatform.system == "aarch64-darwin") {
        home.file."bin/hex".source = pkgs.writeShellScript "hex" ''
          exec /Applications/Hex.app/Contents/MacOS/hex "$@"
        '';
      })

      # Agent-controlled Chromium for OpenCode Browse. Chromium is installed
      # by the Homebrew ungoogled-chromium cask, so only write the external
      # extension manifest into its profile directory.
      {
        programs.chromium = {
          enable = true;
          package = null;
          extensions = [
            {
              id = "mfnicocicmmlkpjnaffgihfjhdgjkdjg";
              crxPath = "${pkgs.opencode-browse-extension}";
              version = pkgs.opencode-browse-extension.version;
            }
          ];
        };
      }
    ]))

  # Environmental Variables
  {
    home.sessionVariables = {
      # Disable Homebrew analytics collection
      HOMEBREW_NO_ANALYTICS = 1;
      # Set default editor to nvim
      EDITOR = "nvim";
      # Set locale to UTF-8
      LANG = "en_US.UTF-8";
    };
  }
]
