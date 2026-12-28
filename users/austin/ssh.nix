# SSH configuration for austin user - Combined data and configuration
# This file contains all SSH-related data and configuration logic in a single place
{ lib, pkgs, hostName ? "", sandboxHosts ? [ ], ... }:

let
  browseKeys = import ../../lib/opencode-browse-keys.nix;

  # ============================================================================
  # SSH Configuration Data
  # ============================================================================

  # Machine definitions with their SSH public keys
  machines = {
    monaco = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEi5vWCZakanx3my3yk8XrGItqffYec/XKtLW+kbrlJ2";
      hostname = "monaco.impetuo.us";
      user = "austin";
      port = 22;
      capabilities = [ "ios-devices" "home-assistant" ];
    };

    silver = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPltIgPNj7bpMDFuKQUmx+ZzwDBHOHFqLFokTTEeoOsb";
      hostname = "silver.impetuo.us";
      user = "austin";
      port = 22;
    };

    plutonium = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDlZp70fv8pxvVtTTTx9juvvce/X1Ls3cUWR6l31WWQs";
      hostname = "plutonium.impetuo.us";
      user = "austin";
      port = 22;
    };

    molybdenum = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINmELnQH/n96+5+eK3JPsDHG4QCY0BhtBalTVg0MPYG4";
      hostname = "molybdenum.impetuo.us";
      user = "austin";
      port = 22;
    };

    siberia = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJYQOiy2ndkowGzWi7Y5uNoEqCum9LV6uCQ/CmNBO/BI";
      hostname = "siberia.impetuo.us";
      user = "austin";
      port = 22;
    };

    naphthalene = {
      key = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCmGtvPZaFDfYwfwNCMt8cD1PE9p9Ef3WqifXzwxGVcnwaHR7woaI/Pj8dRy7Y2ZAvJadDkIL9rzf58KwsvQMuRvzOrS+PFwlJlSCt1w2bDYgDWess0hO7IIQ80812QebF3Kg++QUjaGErwnxaYpul3/kfGIYBtki/v2IJCUHassX8Og5pdlj8RJP5SVfslEidEcD0K/Mp/70IcNpyoHv2W4K+q2ere/eUjOHND6Mm+hawNk/USpOPpYdkxjgOz7r3AxCCRPtRYsabWW2HLhIPRYvlqyvbVjdIAq3RawIg6IZTuUF/bu7D1ovcNFh2sZCfQ82U7y/W+BtV2fsrzPHo7T8O9q5Lpyb+bYSKKEZmjp9W3x+XHtOlwunbXbajMBXevLNQzCopYDrLT05BnmjmT8NWwgxapoeCvOb6+cnBArgi0LaWE9g0VKOjnMVl/AmeKEcHK8G418nODlYdQCaCRGHnYwS98YENW0JS2mfRoJEtV0MRAPErwRvSHak3YQiT1Z9zPfBtCqJ8JfrMXV6f8ZVtLf7bK/m+1IF3J1GqDt1N6kwYzvcrZFvLL3tv6BtDTvWcqR2kBiJlDqW3X1+L3ZLMkgrVm4+YQMwRyBbbm3ufdzaGeF220R81bjPYGhhgf/LHu3UgQ7FyHaf2JikDr2goxOTmLvBM/sj++diolKw==";
      hostname = "naphthalene.impetuo.us";
      user = "austin";
      port = 22;
    };
  };

  # Device keys (iOS devices, Windows machines, etc.)
  devices = {
    bradley = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHoANHywPMoqstT5RNJ/s1rd43C47Iw4gO6RRjLK7FLR";
      description = "iOS device - bradley";
    };

    halsey = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIm56by8poUWuitW20966Mjw+MiVowwtZQR39rbYASm1";
      description = "iOS device - halsey";
    };

    nimitz = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL5iqDoFpbUH1RmiCGLqfmXzjo1RBZePpZDXaF9bKF1Q";
      description = "iOS device - nimitz";
    };

    mckinley = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOzAvkC7u31iGU33SxdvhytEf+T3uqhxqFsK/9qZ0qt0";
      description = "Windows device - mckinley";
    };

    mckean = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPJ/X4/0/gzWK0bIAUGZ7J+XE9VBRY1xcjBtT2uTrbzT";
      description = "Home Assistant server - mckean";
    };
  };

  # Known hosts data (host keys for SSH client)
  knownHosts = {
    "monaco.impetuo.us" = {
      key = browseKeys.monacoHost;
      keyType = "ssh-ed25519";
    };

    "silver.impetuo.us" = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEEasqUb7EN/yKS02tfVNvz8nYzgOhw0DDLz/rTR86Nw";
      keyType = "ssh-ed25519";
    };

    "siberia.impetuo.us" = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJYQOiy2ndkowGzWi7Y5uNoEqCum9LV6uCQ/CmNBO/BI";
      keyType = "ssh-ed25519";
    };

    "naphthalene.impetuo.us" = {
      key = machines.naphthalene.key;
      keyType = "ssh-rsa";
    };

    "github.com" = {
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
      keyType = "ssh-ed25519";
    };
  };

  # Legacy VM configurations (if needed)
  legacyVMs = {
    # Example for future use:
    # old-vm = {
    #   hostname = "192.168.1.100";
    #   user = "root";
    #   port = 2222;
    #   keyType = "ssh-rsa";  # For older systems that don't support ed25519
    # };
  };

  # Special device configurations (3D printers, IoT devices, etc.)
  specialDevices = {
    # Example for devices that only support ssh-rsa:
    # printer3d = {
    #   hostname = "printer.local";
    #   user = "pi";
    #   port = 22;
    #   keyType = "ssh-rsa";
    #   description = "3D printer with ssh-rsa requirement";
    # };
  };

  # SSH client match configurations.
  # rbw's agent holds the private keys; IdentityFile points at the matching
  # public key so OpenSSH offers only that key instead of every identity in the
  # vault. No agent forwarding.
  sshMatches =
    # Generate machine-specific matches, filtering out current machine
    (lib.mapAttrsToList
      (name: machineData:
        {
          condition = "Host ${machineData.hostname}";
          config = {
            HostName = machineData.hostname;
            User = machineData.user;
            Port = machineData.port;
            IdentityFile = "~/.ssh/rbw/${lib.toLower hostName}.pub";
          };
        }
      )
      (lib.filterAttrs (name: machineData: lib.toLower name != lib.toLower hostName) machines))
    ++
    [
      {
        condition = "Host gitea.impetuo.us";
        config = {
          HostName = "gitea.impetuo.us";
          User = "git";
          Port = 22;
          IdentityFile = "~/.ssh/rbw/gitea.pub";
        };
      }
      {
        condition = "Host github.com";
        config = {
          HostName = "github.com";
          User = "git";
          Port = 22;
          IdentityFile = "~/.ssh/rbw/github.pub";
        };
      }
      {
        condition = "Host nietzsche.impetuo.us";
        config = {
          HostName = "nietzsche.impetuo.us";
          User = "austin";
          Port = 22;
          IdentityFile = "~/.ssh/rbw/nietzsche.pub";
        };
      }
    ];

  # Capability definitions
  capabilities = {
    ios-devices = {
      description = "Machines that accept iOS device connections";
      authorizedKeys = [ "bradley" "halsey" "nimitz" "mckinley" ];
    };

    home-assistant = {
      description = "Machines that accept Home Assistant server connections";
      authorizedKeys = [ "mckean" ];
    };
  };

  # ============================================================================
  # Helper Functions
  # ============================================================================

  # Helper function to check if a machine has a specific capability
  hasCapability = capability: machine:
    lib.elem capability (machine.capabilities or [ ]);

  # Helper function to get current machine data
  getCurrentMachine = hostName:
    machines.${lib.toLower hostName} or null;

  # Generate authorized keys based on machine capabilities
  generateAuthorizedKeys = machine:
    let
      # Always include machine keys (for inter-machine communication)
      machineKeys = lib.mapAttrsToList (name: machineData: machineData.key) machines;

      # Add device keys if machine has ios-devices capability
      iosDeviceKeys =
        if hasCapability "ios-devices" machine
        then lib.mapAttrsToList (name: deviceData: deviceData.key) devices
        else [ ];

      # Add Home Assistant keys if machine has home-assistant capability
      homeAssistantKeys =
        if hasCapability "home-assistant" machine
        then
          lib.mapAttrsToList (name: deviceData: deviceData.key)
            (lib.filterAttrs
              (name: deviceData:
                lib.elem name capabilities.home-assistant.authorizedKeys
              )
              devices)
        else [ ];
    in
    machineKeys ++ iosDeviceKeys ++ homeAssistantKeys;

  # Generate SSH client configuration from match rules (deprecated - kept for reference)
  # generateSSHMatches = matches:
  #   lib.concatStringsSep "\n" (map
  #     (match: ''
  #       ${match.condition}
  #         ${lib.concatStringsSep "\n  " (lib.mapAttrsToList (key: value: "${key} ${toString value}") match.config)}
  #     '')
  #     matches);

  # Convert sshMatches list to Home Manager 26.05 OpenSSH settings.
  generateMatchBlocks = matches:
    lib.listToAttrs (map
      (match:
        let
          # Extract hostname from "Host hostname" condition
          hostPattern = lib.removePrefix "Host " match.condition;

          # Map config fields to native OpenSSH directive names.
          # Only include non-null values
          config = lib.filterAttrs (n: v: v != null) {
            HostName = match.config.HostName or null;
            User = match.config.User or null;
            Port = match.config.Port or null;
            IdentityFile =
              if (match.config.IdentityFile or null) != null
              then [ match.config.IdentityFile ]
              else null;
          };
        in
        {
          name = hostPattern;
          value = config;
        })
      matches);

  # Generate known_hosts content
  generateKnownHosts = hosts:
    lib.concatStringsSep "\n" (lib.mapAttrsToList
      (hostname: hostData:
        "${hostname} ${hostData.key}"
      )
      hosts);

  # ============================================================================
  # Computed Values
  # ============================================================================

  # Sandbox VMs authorize the Monaco key for Darwin clients and Silver's own
  # machine key (machines/opencode/configuration.nix).
  sandboxClientKey =
    if lib.toLower hostName == "silver" then "silver" else "monaco";

  sandboxSshSettings = {
    User = "austin";
    IdentityAgent = "~/.ssh/rbw-agent.sock";
    IdentityFile = [ "~/.ssh/rbw/${sandboxClientKey}.pub" ];
    IdentitiesOnly = true;
  };

  sandboxSshEnabled =
    pkgs.stdenv.isDarwin || lib.toLower hostName == "silver";

  sandboxSshBlocks = lib.listToAttrs (lib.concatMap
    (host:
      lib.optionals (host.access.ssh or false) [
        { name = host.name; value = sandboxSshSettings; }
        { name = "${host.name}.impetuo.us"; value = sandboxSshSettings; }
      ])
    sandboxHosts);

  # Sandboxes may invoke only the forced Browse MCP command on Monaco. Their
  # per-sandbox host keys are not shared with any other machine.
  browseMcpAuthorizedKeys =
    lib.optionals (lib.toLower hostName == "monaco")
      (lib.mapAttrsToList
        (name: key: ''restrict,from="${browseKeys.sandboxClientCidr}",command="/run/current-system/sw/bin/browse mcp" ${key} sandbox-${name}-browse'')
        browseKeys.sandboxHosts);

  # Get current machine configuration
  currentMachine = getCurrentMachine hostName;

  # Determine authorized keys for this machine
  authorizedKeys =
    (if currentMachine != null
    then generateAuthorizedKeys currentMachine
    else lib.mapAttrsToList (name: machineData: machineData.key) machines) # fallback to machine keys only
    ++ browseMcpAuthorizedKeys;

in
{
  # Note: agenix secrets are configured via age.secrets below, not via imports

  # Home Manager now supports enableDefaultConfig for explicit defaults.
  # We disable defaults and declare our desired Host * settings below.

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    # Global options (unindented, at top of config)
    extraOptionOverrides = {
      # Only offer the IdentityFile selected for each host. rbw holds many
      # keys; letting the agent offer all of them trips MaxAuthTries.
      IdentitiesOnly = "yes";
      # Terminal and security settings
      SetEnv = {
        TERM = "xterm-256color";
      };
      StrictHostKeyChecking = "accept-new";
    };

    # Host-specific settings (generates separate Host blocks)
    # NOTE: matchBlocks was renamed to settings in HM 26.05
    settings = {
      # Use rbw's stable agent symlink only for local sessions. In an SSH
      # login, leave IdentityAgent unset so OpenSSH can use sshd's forwarded
      # SSH_AUTH_SOCK instead of the local rbw socket.
      "Match host * exec \"test -z $SSH_CONNECTION\"" = {
        IdentityAgent = "~/.ssh/rbw-agent.sock";
      };
    } // generateMatchBlocks sshMatches // lib.optionalAttrs sandboxSshEnabled (sandboxSshBlocks // {
      # OpenCode/Rex sandbox VMs live on the isolated VLAN. Use the machine
      # key from rbw so named sandboxes (selected via metadata access.ssh) and
      # ad-hoc VLAN addresses are reachable without adding a client-specific
      # key to the repo.
      "10.1.50.*" = sandboxSshSettings;
    }) // {
      # Manual "*" block with only desired defaults (no multiplexing options)
      "*" = {
        ForwardAgent = false;
        AddKeysToAgent = "no";
        Compression = false;
        ServerAliveInterval = 0;
        ServerAliveCountMax = 3;
        HashKnownHosts = false;
        UserKnownHostsFile = "~/.ssh/known_hosts ~/.ssh/known_hosts_nix";
        ControlMaster = "no";
        ControlPath = "~/.ssh/master-%r@%n:%p";
        ControlPersist = "no";
      };


    };
  };

  # Deploy authorized_keys via home-manager (works on both Darwin and NixOS)
  # force = true prevents backup conflicts when activation scripts convert symlinks to regular files
  home.file.".ssh/authorized_keys" = {
    text = lib.concatStringsSep "\n" authorizedKeys;
    force = true;
  };

  # Create Nix-managed known_hosts file (read-only)
  home.file.".ssh/known_hosts_nix" = {
    text = generateKnownHosts knownHosts;
    force = true;
  };

  # Public keys used as IdentityFile selectors. Private keys stay in rbw;
  # OpenSSH offers only the selected public key and asks rbw to sign. Internal
  # hosts use this machine's key, named after the machine rather than a generic
  # "current".
  home.file.".ssh/rbw/${lib.toLower hostName}.pub" = lib.mkIf (currentMachine != null) {
    text = currentMachine.key;
    force = true;
  };

  home.file.".ssh/rbw/gitea.pub" = {
    text = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIEJ1IM3NR7kgKuZ/zkD89KpYsQvnxTdFOKAm974PfOv";
    force = true;
  };

  home.file.".ssh/rbw/github.pub" = {
    text = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOvrhmMT3zfmFyOZx3buzoZBrL5RuAFnrf4PohrYjrM2";
    force = true;
  };

  home.file.".ssh/rbw/nietzsche.pub" = {
    text = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIETrnFlZK34DorsbbetCJoRtEHS3r7yAUI5EcSP1hX0y";
    force = true;
  };

  # Ensure writable known_hosts file exists for dynamic host entries
  home.activation.ensureWritableKnownHosts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -f "$HOME/.ssh/known_hosts" ]; then
      $DRY_RUN_CMD touch "$HOME/.ssh/known_hosts"
    fi
  '';

  # Fix SSH file permissions - home-manager files are immutable Nix store
  # symlinks; authorized_keys must be 600 and known_hosts can be 644.
  home.activation.sshFilePermissions = {
    after = [ "writeBoundary" ];
    before = [ "restartVicinae" ];
    data = ''
      if [ -f "$HOME/.ssh/authorized_keys" ]; then
        $DRY_RUN_CMD cp -L "$HOME/.ssh/authorized_keys" "$HOME/.ssh/authorized_keys.tmp"
        $DRY_RUN_CMD chmod 600 "$HOME/.ssh/authorized_keys.tmp"
        $DRY_RUN_CMD mv "$HOME/.ssh/authorized_keys.tmp" "$HOME/.ssh/authorized_keys"
      fi

      if [ -f "$HOME/.ssh/known_hosts_nix" ]; then
        $DRY_RUN_CMD cp -L "$HOME/.ssh/known_hosts_nix" "$HOME/.ssh/known_hosts_nix.tmp"
        $DRY_RUN_CMD chmod 644 "$HOME/.ssh/known_hosts_nix.tmp"
        $DRY_RUN_CMD mv "$HOME/.ssh/known_hosts_nix.tmp" "$HOME/.ssh/known_hosts_nix"
      fi

      # IdentityFile is subject to private-key permission checks even when the
      # file only contains a public key. Copy the store symlinks to real 600
      # files so OpenSSH accepts them.
      $DRY_RUN_CMD rm -f "$HOME/.ssh/rbw/current.pub"
      if [ -d "$HOME/.ssh/rbw" ]; then
        for f in "$HOME"/.ssh/rbw/*.pub; do
          [ -e "$f" ] || continue
          $DRY_RUN_CMD cp -L "$f" "$f.tmp"
          $DRY_RUN_CMD chmod 600 "$f.tmp"
          $DRY_RUN_CMD mv "$f.tmp" "$f"
        done
      fi
    '';
  };

}
