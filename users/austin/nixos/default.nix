# users/austin/nixos/default.nix
{ config
, pkgs
, unstable
, autopkgs
, lib
, osConfig ? { }
, govault
, ...
}:
let
  windowManagers = osConfig._astn.machine.windowManagers or [
    "gnome"
    "hyprland"
  ];
  hasWindowManager = name: builtins.elem name windowManagers;

  # Per-user natural scrolling across every GUI session (GNOME, Hyprland, i3).
  # Consider grouping this and future cross-session GUI switches into a
  # nested gui attrset later.
  naturalScrolling = true;

  # GoVault's mainProgram is the gv CLI; window-manager bindings launch the
  # desktop client explicitly. The package is installed by govault.nix.
  govaultPackage =
    govault.packages.${pkgs.stdenv.hostPlatform.system}.govault;
  passwordManagerCommand = "${govaultPackage}/bin/govault";
in
lib.mkMerge [
  {
    # nixos settings that don't deserve separate flake
    # Environmental Variables
    home.sessionVariables = {
      # Set default editor to nvim
      EDITOR = "nvim";
    };

    # Keep graphical user services pointed at rbw's stable agent symlink.
    # Interactive shells set SSH_AUTH_SOCK in rbw.nix and preserve sshd's
    # forwarded socket when the shell is running over SSH.
    systemd.user.sessionVariables = {
      SSH_AUTH_SOCK = "${config.home.homeDirectory}/.ssh/rbw-agent.sock";
    };

    # Cursor theme configuration (unified across Wayland/X11/GTK)
    home.pointerCursor = {
      name = "breeze_cursors";
      size = 24;
      package = pkgs.kdePackages.breeze;
      gtk.enable = true;
    };

    # Enable dconf for GSettings-backed preferences (Nemo, Nautilus, etc.)
    dconf.enable = true;

    # Prefer dark appearance across GTK, GNOME, and portal-aware apps.
    dconf.settings."org/gnome/desktop/interface" = {
      color-scheme = "prefer-dark";
      gtk-theme = "Adwaita-dark";
    };
  }

  # Agent-controlled Chromium for OpenCode Browse.
  {
    programs.chromium = {
      enable = true;
      package = pkgs.ungoogled-chromium;
      commandLineArgs = [
        "--silent-debugger-extension-api"
        "--force-dark-mode"
      ];
      extensions = [
        {
          id = "mfnicocicmmlkpjnaffgihfjhdgjkdjg";
          crxPath = "${pkgs.opencode-browse-extension}";
          version = pkgs.opencode-browse-extension.version;
        }
      ];
    };
  }

  # Nautilus (GNOME Files): set default view to list view
  (lib.mkIf (hasWindowManager "gnome") {
    dconf.settings."org/gnome/nautilus/preferences" = {
      default-folder-viewer = "list-view";
    };
  })

  # GNOME: start sessions with NumLock on. Mutter restores numlock-state only
  # when remember-numlock-state is enabled (setting it to false forces NumLock
  # off), so both keys are set explicitly here.
  (lib.mkIf (hasWindowManager "gnome") {
    dconf.settings."org/gnome/desktop/peripherals/keyboard" = {
      numlock-state = true;
      remember-numlock-state = true;
    };
  })

  # GNOME: natural scrolling for mice and touchpads (per-user via dconf).
  (lib.mkIf (hasWindowManager "gnome") {
    dconf.settings = {
      "org/gnome/desktop/peripherals/mouse" = {
        natural-scroll = naturalScrolling;
      };
      "org/gnome/desktop/peripherals/touchpad" = {
        natural-scroll = naturalScrolling;
      };
    };
  })

  # GNOME: match the Hyprland idle schedule (screensaver at 20 minutes, lock at
  # 60 minutes). GNOME's screensaver activates after idle-delay and locks
  # lock-delay seconds later, so 1200 + 2400 = 3600 seconds total. GNOME's
  # power/screensaver integration also locks before suspend and hibernate.
  (lib.mkIf (hasWindowManager "gnome") {
    dconf.settings = {
      "org/gnome/desktop/session" = {
        idle-delay = lib.hm.gvariant.mkUint32 1200;
      };
      "org/gnome/desktop/screensaver" = {
        lock-enabled = true;
        lock-delay = lib.hm.gvariant.mkUint32 2400;
        idle-activation-enabled = true;
      };
    };
  })

  # nixos packages
  (import ./packages.nix { inherit config pkgs unstable; })

  # Optional application presets
  (import ./presets { inherit config pkgs unstable autopkgs lib osConfig; })

  # NixOS-only shell theming
  (import ./ohmyposh.nix { inherit config; })

  # Hyprland configuration
  (lib.mkIf (hasWindowManager "hyprland")
    (import ./hyprland {
      inherit config pkgs unstable lib autopkgs naturalScrolling
        passwordManagerCommand;
    }))

  # i3 configuration
  (lib.mkIf (hasWindowManager "i3")
    (import ./i3 {
      inherit config pkgs unstable lib naturalScrolling
        passwordManagerCommand;
    }))

  # Vicinae launcher configuration
  (import ./vicinae.nix { inherit config pkgs lib osConfig; })
]
