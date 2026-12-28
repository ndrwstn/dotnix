# systems/nixos/default.nix
# NixOS-specific configuration
{ config
, pkgs
, lib
, hackFixes
, ...
}:
let
  brotherPrinterHost = "brother.impetuo.us";
  brotherPrinterPort = "631";
  brotherPrinterUnavailableMessage = "Info: Brother printer is unavailable; skipping printer setup.";
in
{
  imports = [
    ./broadcom.nix
    ./wifi.nix
    ./presets
  ];

  nixpkgs.overlays = import ../../overlays { inherit hackFixes; };

  warnings = hackFixes.nixos.warnings;

  # Allow unfree packages (required for copilot-language-server)
  nixpkgs.config.allowUnfree = true;

  # Enable nix-ld for dynamically linked binaries (e.g., opencode from nixautopkgs)
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      # Core runtime libraries
      zlib
      zstd
      stdenv.cc.cc
      curl
      openssl

      # System libraries commonly needed
      attr
      libssh
      bzip2
      libxml2
      acl
      libsodium
      util-linux
      xz
      systemd

      # Additional libraries for bun-based applications
      brotli
      libffi
      gmp
      libGL
      vulkan-loader

      # X11/graphics support (for opencode-desktop)
      libx11
      libxext
      libxrender
      libxcursor
      libxfixes
      libxcomposite
      libxdamage
      libxrandr
      libxcb
      libxscrnsaver
      libxshmfence

      # Additional desktop dependencies
      gtk3
      glib
      dbus
      fontconfig
      freetype
      cairo
      pango
      gdk-pixbuf
      atk
      at-spi2-atk
      at-spi2-core
      cups
      nspr
      nss
      alsa-lib
      expat
      libdrm
      mesa
      libxkbcommon
      libepoxy
    ];
  };

  # Enable dbus for zathura synctex
  services.dbus.enable = true;

  # Enable sound with pipewire
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  services.pulseaudio.enable = false;

  # Enable common services
  services = {
    # Enable printing support
    printing.enable = true;

    # Enable SSH daemon for agenix host key generation
    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";
        AllowAgentForwarding = true;
      };
    };

    # GNOME Keyring provides the freedesktop Secret Service used by GoVault
    # and other desktop apps. Its SSH agent was removed in gnome-keyring 50,
    # and GCR's replacement stays disabled below, so rbw remains the only
    # SSH agent and owner of SSH_AUTH_SOCK.
    gnome.gnome-keyring.enable = true;

    # Disable GCR's SSH agent socket; it otherwise runs
    # `systemctl --user set-environment SSH_AUTH_SOCK=%t/gcr/ssh` and
    # overwrites the rbw SSH agent socket in the user manager.
    gnome.gcr-ssh-agent.enable = lib.mkForce false;

    # Syncthing is configured per-user via home-manager

    # Enable iSCSI support
    openiscsi = {
      enable = true;
      name = "iqn.2025-01.us.impetuo.${config.networking.hostName}";
    };
  };

  # Socket-only activation for iscsid: the upstream nixpkgs module enables
  # both the service (wantedBy multi-user.target) and the socket
  # (wantedBy sockets.target), causing a conflict during switch activations
  # ("Socket service iscsid.service already active, refusing.").
  # Socket-only avoids this and is the recommended systemd pattern.
  systemd.services.iscsid.wantedBy = lib.mkForce [ ];

  systemd.services.brother-mfc-l8900 = {
    description = "Configure Brother MFC-L8900 printer";
    after = [ "cups.service" "agenix.service" "network-online.target" ];
    requires = [ "cups.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      if [ ! -f "/run/agenix/general" ]; then
        echo "Printer secret /run/agenix/general not found; skipping printer setup."
        exit 0
      fi

      printerUri="$(${pkgs.jq}/bin/jq -r '.printers.brother_mfc_l8900.uri' /run/agenix/general)"
      if [ -z "$printerUri" ] || [ "$printerUri" = "null" ]; then
        echo "Printer URI not found in /run/agenix/general; skipping printer setup."
        exit 0
      fi

      if ! ${pkgs.nmap}/bin/ncat -z -w 2 "${brotherPrinterHost}" "${brotherPrinterPort}"; then
        echo "${brotherPrinterUnavailableMessage}"
        exit 0
      fi

      if ${pkgs.cups}/bin/lpadmin -p "Brother_MFC_L8900" -v "$printerUri" -m everywhere -E; then
        ${pkgs.cups}/bin/lpadmin -d "Brother_MFC_L8900" || \
          echo "Info: Could not set Brother_MFC_L8900 as the default printer."
        exit 0
      fi

      echo "Info: Could not configure Brother_MFC_L8900; skipping printer setup."
      exit 0
    '';
  };

  # Disable GNOME's GCR SSH agent to prevent SSH_AUTH_SOCK override
  # This lets rbw's SSH agent work properly
  environment.variables = {
    GSM_SKIP_SSH_AGENT_WORKAROUND = "1";
    # Prevent Seahorse from setting SSH_ASKPASS and interfering with rbw
    SSH_ASKPASS = lib.mkForce "";
  };

  # Enable networking
  networking = {
    networkmanager.enable = true;

    # Enable firewall with Syncthing ports
    # Syncthing requires these ports for device discovery and synchronization
    firewall = {
      enable = true; # Explicitly enable firewall (default in NixOS)
      allowedTCPPorts = [
        22000 # Syncthing sync protocol (TCP)
      ];
      allowedUDPPorts = [
        22000 # Syncthing sync protocol (QUIC/UDP)
        21027 # Syncthing local discovery broadcasts
      ];
    };
  };

  # Set your time zone
  time.timeZone = "America/New_York";

  # Select internationalization properties
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  #
  hardware = {
    logitech.wireless = {
      enable = true;
      enableGraphical = true;
    };
  };

  #
  environment.systemPackages = with pkgs; [
    # Provides mount.cifs and friends for SMB/CIFS shares
    cifs-utils
    solaar
    usbutils

  ];

  # Ensure local state/profile directories exist with proper permissions
  systemd.tmpfiles.rules = [
    "d /home/austin/.local/state 0755 austin users -"
    "d /home/austin/.local/state/nix 0755 austin users -"
    "d /home/austin/.local/state/nix/profiles 0755 austin users -"
    "d /nix/var/nix/profiles/per-user/austin 0755 austin users -"
  ];
}
