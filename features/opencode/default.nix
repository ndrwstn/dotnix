# Reusable OpenCode v2 server feature for NixOS guests.
{ config, lib, pkgs, opencode, ... }:

let
  cfg = config.features.opencode;
  serviceUser = cfg.user;
  serviceHome =
    if serviceUser == "opencode" then "/var/lib/opencode" else "/home/${serviceUser}";
  createOpenCodeUser = serviceUser == "opencode";
in
{
  options.features.opencode = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "opencode";
      description = ''
        The account that runs `opencode serve` and owns its OpenCode state.

        Leave this as `opencode` for a dedicated service account, or set it to
        the interactive user (for example `austin`) when the OpenCode TUI and
        the server should share one home and one session store.
      '';
    };

    configRepo = lib.mkOption {
      type = lib.types.str;
      default = "git@gitea.impetuo.us:austin/opencode-config.git";
      description = "Normal OpenCode config repository for ~/.config/opencode.";
    };

    configBranch = lib.mkOption {
      type = lib.types.str;
      default = "master";
      description = "Branch cloned when no editable /projects/opencode worktree exists.";
    };
  };

  config = lib.mkIf pkgs.stdenv.isLinux {
    users.groups.projects = { };
    users.users.opencode = lib.mkIf createOpenCodeUser {
      description = "opencode server";
      isSystemUser = true;
      group = "projects";
      home = "/var/lib/opencode";
      createHome = true;
    };
    users.users.${serviceUser}.extraGroups = [ "projects" ];

    environment.systemPackages = with pkgs; [
      opencode
      fd
      git
      jq
      ripgrep
      sqlite
      tmux
      gh
      tea
      unzip
      zip
      p7zip
      bzip2
      # OpenCode v2 has no `attach` command. The TUI discovers the managed
      # background service through ~/.local/state/opencode/service.json; this
      # wrapper exists only to give the sandbox session a familiar name.
      (writeShellScriptBin "opencode-sandbox" ''
        exec ${opencode}/bin/opencode "$@"
      '')
    ];

    # OpenCode is distributed as a dynamically linked runtime by nixautopkgs.
    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        acl
        attr
        bzip2
        curl
        libssh
        libxml2
        openssl
        stdenv.cc.cc
        util-linux
        xz
        zlib
        zstd
      ];
    };

    # The sandbox VLAN is the network boundary. OpenCode is a server, so bind
    # it on the VM's network. The machine config restricts 4096 to the private
    # 10/8 space. The OpenCode v2 service keeps its own Basic Auth password;
    # use `opencode pair --url` to mint a link for the LAN address.
    # Deploy the normal OpenCode config into the user's XDG config. If the
    # repo is a normal editable project on this host, point at that worktree;
    # otherwise keep a pull-only clone under ~/.config/opencode/repo.
    systemd.services.opencode-config = {
      description = "Deploy the OpenCode config into the user XDG config";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" "sandbox-projects.service" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils ];
      environment = {
        GIT_SSH_COMMAND = "/run/current-system/sw/bin/git-ssh";
        GIT_TERMINAL_PROMPT = "0";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = serviceUser;
        Group = "projects";
      };
      script = ''
        set -eu
        dest="${serviceHome}/.config/opencode"
        project=/projects/opencode/master
        if [ -d "$project" ]; then
          src="$project"
        else
          src="$dest/repo"
          if [ ! -d "$src/.git" ]; then
            mkdir -p "$dest"
            git clone --recurse-submodules --branch ${lib.escapeShellArg cfg.configBranch} \
              ${lib.escapeShellArg cfg.configRepo} "$src"
          fi
        fi
        if [ ! -d "$src" ]; then
          echo "opencode-config: no config source at $src" >&2
          exit 1
        fi
        mkdir -p "$dest"
        for name in opencode.json AGENTS.md cli.json agents skills themes; do
          rm -rf "$dest/$name"
        done
        ln -s "$src/config.json" "$dest/opencode.json"
        ln -s "$src/instructions.md" "$dest/AGENTS.md"
        ln -s "$src/cli.json" "$dest/cli.json"
        ln -s "$src/agents" "$dest/agents"
        ln -s "$src/skills" "$dest/skills"
        ln -s "$src/themes" "$dest/themes"
      '';
    };

    systemd.services.opencode-serve = {
      description = "OpenCode v2 HTTP server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "opencode-config.service" ];
      wants = [ "network-online.target" "opencode-config.service" ];
      path = [ pkgs.git pkgs.openssh ];
      serviceConfig = {
        User = serviceUser;
        Group = "projects";
        WorkingDirectory = "/projects";
        Environment = [
          "HOME=${serviceHome}"
          "XDG_CONFIG_HOME=${serviceHome}/.config"
          "XDG_DATA_HOME=${serviceHome}/.local/share"
          "XDG_STATE_HOME=${serviceHome}/.local/state"
        ];
        ExecStart = "${opencode}/bin/opencode serve --service --hostname 0.0.0.0 --port 4096";
        Restart = "on-failure";
        ReadWritePaths = [ "/projects" serviceHome ];
      } // lib.optionalAttrs createOpenCodeUser {
        StateDirectory = "opencode";
        StateDirectoryMode = "0750";
      };
    };

    systemd.services.opencode-sqlite-maintenance = {
      description = "Maintain opencode SQLite databases";
      serviceConfig = {
        Type = "oneshot";
        User = serviceUser;
        Group = "projects";
        ExecStart = pkgs.writeShellScript "opencode-sqlite-maintenance" ''
          set -eu
          ${pkgs.findutils}/bin/find ${serviceHome} -type f \( -name '*.db' -o -name '*.sqlite' -o -name '*.sqlite3' \) \
            -exec ${pkgs.sqlite}/bin/sqlite3 '{}' 'PRAGMA optimize;' \;
        '';
      };
    };

    systemd.timers.opencode-sqlite-maintenance = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "weekly";
        Persistent = true;
        Unit = "opencode-sqlite-maintenance.service";
      };
    };
  };
}
