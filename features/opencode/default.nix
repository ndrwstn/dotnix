# Reusable OpenCode v2 server feature for NixOS guests.
{ config, lib, pkgs, opencode, ... }:

let
  cfg = config.features.opencode;
  serviceUser = cfg.user;
  serviceHome =
    if serviceUser == "opencode" then "/var/lib/opencode" else "/home/${serviceUser}";
  createOpenCodeUser = serviceUser == "opencode";
  configSourceSelector = ''
    checkout_ready() {
      local dir="$1" sub_status=""
      [ -d "$dir" ] || return 1
      [ -f "$dir/config.json" ] || return 1
      [ -f "$dir/instructions.md" ] || return 1
      [ -f "$dir/cli.json" ] || return 1
      [ -d "$dir/agents" ] || return 1
      [ -d "$dir/skills" ] || return 1
      [ -d "$dir/themes" ] || return 1
      if [ -e "$dir/.git" ]; then
        if ! sub_status=$(timeout 20 git -C "$dir" submodule status --recursive 2>/dev/null); then
          return 1
        fi
        if ! printf '%s\n' "$sub_status" | while IFS= read -r line; do
          [ -n "$line" ] || continue
          case "$line" in
            " "*) ;;
            *) exit 1 ;;
          esac
        done; then
          return 1
        fi
      fi
      return 0
    }

    select_config_source() {
      local dest="$1" project="$2"
      if [ -d "$project" ] && checkout_ready "$project"; then
        printf '%s\n' "$project"
      elif [ -d "$dest/repo/.git" ] && checkout_ready "$dest/repo"; then
        printf '%s\n' "$dest/repo"
      else
        return 1
      fi
    }
  '';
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

    passwordSecretFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Decrypted agenix sandbox bundle used by the opencode-provision unit to set the OpenCode service password during provisioning.";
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
      util-linux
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
      description = "Link the OpenCode config into the user XDG config";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.coreutils pkgs.git ];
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
        ${configSourceSelector}
        if ! src=$(select_config_source "$dest" "$project"); then
          echo "opencode-config: no ready local config source; run opencode-config-sync" >&2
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

    systemd.services.opencode-config-sync = {
      description = "Fetch or update the fallback OpenCode config repository";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils ];
      environment = {
        GIT_SSH_COMMAND = "/run/current-system/sw/bin/git-ssh";
        GIT_TERMINAL_PROMPT = "0";
      };
      serviceConfig = {
        Type = "oneshot";
        User = serviceUser;
        Group = "projects";
        TimeoutStartSec = "180";
      };
      script = ''
        set -eu
        branch=${lib.escapeShellArg cfg.configBranch}
        dest="${serviceHome}/.config/opencode"
        project=/projects/opencode/master
        src=""
        update_failed=0
        stage_dir=""
        cleanup() {
          if [ -n "$stage_dir" ]; then
            rm -rf "$stage_dir"
          fi
        }
        trap cleanup EXIT
        ${configSourceSelector}

        recover_or_restart() {
          local force="''${1:-0}"
          local need_start=0
          local config_link="${serviceHome}/.config/opencode/opencode.json"
          if [ "$force" -eq 1 ]; then
            need_start=1
          elif [ "$(readlink "$config_link" 2>/dev/null || true)" != "$src/config.json" ]; then
            need_start=1
          fi
          if [ "$need_start" -eq 0 ]; then
            if ! /run/current-system/sw/bin/systemctl is-active --quiet opencode-config.service \
              || ! /run/current-system/sw/bin/systemctl is-active --quiet opencode-serve.service; then
              need_start=1
            fi
          fi
          if [ "$need_start" -eq 1 ]; then
            /run/wrappers/bin/sudo -n /run/current-system/sw/bin/systemctl \
              restart opencode-config.service opencode-serve.service
          fi
        }

        check_clean() {
          local super_status="" sub_status=""
          if ! super_status=$(timeout 60 git -C "$src" status --porcelain --ignore-submodules=all); then
            echo "opencode-config-sync: git status failed for $src" >&2
            return 1
          fi
          if [ -n "$super_status" ]; then
            echo "opencode-config-sync: local changes in $src; refusing to update" >&2
            return 1
          fi
          if ! sub_status=$(timeout 60 git -C "$src" submodule foreach --quiet --recursive \
            'git status --porcelain --untracked-files=no' 2>/dev/null); then
            echo "opencode-config-sync: submodule status failed for $src" >&2
            return 1
          fi
          if [ -n "$sub_status" ]; then
            echo "opencode-config-sync: local changes in a submodule of $src; refusing to update" >&2
            return 1
          fi
          return 0
        }

        prepare_fallback() {
          local new="" old=""
          mkdir -p "$dest"
          stage_dir=$(mktemp -d "$dest/.config-staging.XXXXXX")
          new="$stage_dir/repo"
          if ! timeout 120 git clone --recurse-submodules --branch "$branch" \
            ${lib.escapeShellArg cfg.configRepo} "$new"; then
            echo "opencode-config-sync: config clone failed" >&2
            return 1
          fi
          if ! checkout_ready "$new"; then
            echo "opencode-config-sync: cloned config checkout is incomplete" >&2
            return 1
          fi
          if [ -e "$src" ]; then
            old="$stage_dir/old"
            if ! mv "$src" "$old" || ! mv "$new" "$src"; then
              if [ ! -e "$src" ] && [ -e "$old" ]; then
                if ! mv "$old" "$src"; then
                  echo "opencode-config-sync: failed to restore previous checkout from $old" >&2
                  stage_dir=""
                  return 1
                fi
              fi
              echo "opencode-config-sync: failed to publish new config checkout" >&2
              return 1
            fi
          else
            if ! mv "$new" "$src"; then
              echo "opencode-config-sync: failed to publish config checkout" >&2
              return 1
            fi
          fi
          rm -rf "$stage_dir"
          stage_dir=""
          return 0
        }

        if src="$(select_config_source "$dest" "$project")"; then
          if [ "$src" = "$project" ]; then
            recover_or_restart
            exit 0
          fi
          # Known-good fallback: recover first, then stage a fresh checkout.
          recover_or_restart
          if ! check_clean; then
            update_failed=1
          else
            before=$(timeout 60 git -C "$src" rev-parse HEAD 2>/dev/null || true)
            if ! prepare_fallback; then
              update_failed=1
            else
              after=$(timeout 60 git -C "$src" rev-parse HEAD 2>/dev/null || true)
              if [ -z "$before" ] || [ "$before" != "$after" ]; then
                recover_or_restart 1
              fi
            fi
          fi
          if [ "$update_failed" -ne 0 ]; then
            exit 1
          fi
          exit 0
        fi

        # No ready checkout yet: stage a fresh fallback and only recover after
        # the new checkout and its submodules validate.
        src="$dest/repo"
        if [ -d "$src/.git" ]; then
          if ! check_clean; then
            exit 1
          fi
        fi
        if ! prepare_fallback; then
          exit 1
        fi
        recover_or_restart 1
        exit 0
      '';
    };

    systemd.timers.opencode-config-sync = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnCalendar = "hourly";
        Unit = "opencode-config-sync.service";
      };
    };

    systemd.services.opencode-serve = {
      description = "OpenCode v2 HTTP server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "opencode-config.service" ];
      wants = [ "network-online.target" ];
      requires = [ "opencode-config.service" ];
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

    # One-time provisioning action: not wanted or started by boot. The
    # controller/operator starts this unit after the per-sandbox switch when
    # the OpenCode service state is ready to receive passwords.opencode.
    systemd.services.opencode-provision = lib.mkIf (cfg.passwordSecretFile != null) {
      description = "Provision OpenCode service password from the sandbox secret";
      path = [ pkgs.coreutils pkgs.jq ];
      serviceConfig = {
        Type = "oneshot";
        User = serviceUser;
        Group = "projects";
        WorkingDirectory = "/projects";
        Environment = [
          "HOME=${serviceHome}"
          "XDG_CONFIG_HOME=${serviceHome}/.config"
          "XDG_DATA_HOME=${serviceHome}/.local/share"
          "XDG_STATE_HOME=${serviceHome}/.local/state"
        ];
      };
      script = ''
        set -eu
        secret=${lib.escapeShellArg (if cfg.passwordSecretFile == null then "" else cfg.passwordSecretFile)}
        if [ ! -r "$secret" ]; then
          echo "opencode-provision: sandbox secret is not available" >&2
          exit 1
        fi
        password=$(jq -er '.passwords.opencode | select(type == "string" and length > 0)' "$secret")
        exec ${opencode}/bin/opencode service set password "$password"
      '';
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
