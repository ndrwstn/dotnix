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
          echo "opencode-config: no ready local config source; run opencode-config-provision" >&2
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

    # Fallback config checkout is pull-only and disposable. Explicit
    # provisioning/repair creates it once; user edits belong in the editable
    # /projects/opencode/master worktree. There is no automatic sync timer.
    systemd.services.opencode-config-provision = {
      description = "Create the disposable fallback OpenCode config repository if needed";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.curl ];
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
        gens="$dest/repo.generations"
        pending="$dest/.opencode-config-pending"
        src=""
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

        wait_opencode_ready() {
          local i=0 code=""
          while [ "$i" -lt 20 ]; do
            code=$(curl --silent --output /dev/null --write-out '%{http_code}' \
              --max-time 2 http://127.0.0.1:4096/ 2>/dev/null || true)
            case "$code" in
              2??|3??|401|403)
                return 0
                ;;
            esac
            i=$((i + 1))
            sleep 1
          done
          return 1
        }

        restore_pending_switch() {
          local prev="" cand="" current=""
          [ -f "$pending" ] || return 0
          {
            IFS= read -r prev || true
            IFS= read -r cand || true
          } < "$pending"
          current=$(readlink -f "$dest/repo" 2>/dev/null || true)
          if [ -n "$cand" ] \
            && [ "$current" = "$(readlink -f "$cand" 2>/dev/null || true)" ]; then
            if [ -n "$prev" ] && [ -e "$prev" ]; then
              ln -sfn "$prev" "$dest/repo.next"
              mv -Tf "$dest/repo.next" "$dest/repo"
            else
              rm -f "$dest/repo"
            fi
          fi
          if [ -n "$cand" ]; then
            rm -rf "$cand"
          fi
          rm -f "$pending"
        }

        restore_pending_switch

        if src="$(select_config_source "$dest" "$project")"; then
          recover_or_restart
          if ! wait_opencode_ready; then
            recover_or_restart 1
            if ! wait_opencode_ready; then
              echo "opencode-config-provision: OpenCode is not ready with existing config" >&2
              exit 1
            fi
          fi
          exit 0
        fi

        # No ready checkout: create the fallback once and never replace an
        # existing checkout implicitly. Removal/recreation is an explicit
        # repair action.
        if [ -e "$dest/repo" ] || [ -L "$dest/repo" ]; then
          echo "opencode-config-provision: existing fallback at $dest/repo is not usable; remove it explicitly to recreate" >&2
          exit 1
        fi
        mkdir -p "$dest" "$gens"
        gen=$(mktemp -d "$gens/gen.XXXXXX")
        stage_dir="$gen"
        if ! timeout 120 git clone --recurse-submodules --branch "$branch" \
          ${lib.escapeShellArg cfg.configRepo} "$gen"; then
          echo "opencode-config-provision: config clone failed" >&2
          exit 1
        fi
        if ! checkout_ready "$gen"; then
          echo "opencode-config-provision: cloned config checkout is incomplete" >&2
          exit 1
        fi
        # Keep the validated generation outside staging cleanup before the
        # atomic switch, and journal the switch for interrupted-run recovery.
        stage_dir=""
        printf '%s\n%s\n' "" "$gen" > "$pending.tmp"
        chmod 600 "$pending.tmp"
        mv -f "$pending.tmp" "$pending"
        if ! ln -sfn "$gen" "$dest/repo.next" \
          || ! mv -Tf "$dest/repo.next" "$dest/repo"; then
          rm -f "$dest/repo.next" "$pending"
          rm -rf "$gen"
          echo "opencode-config-provision: failed to publish fallback checkout" >&2
          exit 1
        fi
        src="$dest/repo"
        if ! recover_or_restart 1 || ! wait_opencode_ready; then
          echo "opencode-config-provision: new fallback failed readiness; unpublishing" >&2
          if [ -L "$dest/repo" ] \
            && [ "$(readlink -f "$dest/repo" 2>/dev/null || true)" = "$(readlink -f "$gen" 2>/dev/null || true)" ]; then
            rm -f "$dest/repo"
          fi
          rm -rf "$gen"
          rm -f "$pending"
          exit 1
        fi
        rm -f "$pending"
        exit 0
      '';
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
