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

    # Fallback config checkout is pull-only and disposable. User edits belong
    # in the editable /projects/opencode/master worktree. This unit is invoked
    # during provisioning/repair; there is no automatic sync timer.
    systemd.services.opencode-config-sync = {
      description = "Fetch or update the disposable fallback OpenCode config repository";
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
        src=""
        new_gen=""
        previous_repo=""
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

        wait_opencode_ready() {
          local i=0 code=""
          while [ "$i" -lt 20 ]; do
            code=$(curl --silent --output /dev/null --write-out '%{http_code}' \
              --max-time 2 http://127.0.0.1:4096/ 2>/dev/null || true)
            if [ -n "$code" ] && [ "$code" != "000" ]; then
              return 0
            fi
            i=$((i + 1))
            sleep 1
          done
          return 1
        }

        check_clean() {
          local super_status="" sub_status="" current_branch="" local_branches="" stashes="" ahead=""
          if ! current_branch=$(timeout 60 git -C "$src" symbolic-ref --quiet --short HEAD); then
            echo "opencode-config-sync: fallback checkout is detached or not on a branch" >&2
            return 1
          fi
          if [ "$current_branch" != "$branch" ]; then
            echo "opencode-config-sync: fallback checkout is on '$current_branch', expected '$branch'" >&2
            return 1
          fi
          if ! local_branches=$(timeout 60 git -C "$src" for-each-ref --format='%(refname:short)' refs/heads); then
            echo "opencode-config-sync: could not inspect local branches for $src" >&2
            return 1
          fi
          if [ "$local_branches" != "$branch" ]; then
            echo "opencode-config-sync: fallback checkout has local branches; use $project for edits" >&2
            return 1
          fi
          if ! stashes=$(timeout 60 git -C "$src" stash list); then
            echo "opencode-config-sync: could not inspect stashes for $src" >&2
            return 1
          fi
          if [ -n "$stashes" ]; then
            echo "opencode-config-sync: fallback checkout has stashes; use $project for edits" >&2
            return 1
          fi
          if ! ahead=$(timeout 60 git -C "$src" rev-list --count "origin/$branch..HEAD"); then
            echo "opencode-config-sync: could not inspect local commits for $src" >&2
            return 1
          fi
          if [ "$ahead" -ne 0 ]; then
            echo "opencode-config-sync: fallback checkout has local commits; use $project for edits" >&2
            return 1
          fi
          if ! super_status=$(timeout 60 git -C "$src" status --porcelain --ignore-submodules=all --untracked-files=all); then
            echo "opencode-config-sync: git status failed for $src" >&2
            return 1
          fi
          if [ -n "$super_status" ]; then
            echo "opencode-config-sync: fallback checkout has local files; use $project for edits" >&2
            return 1
          fi
          if ! sub_status=$(timeout 60 git -C "$src" submodule foreach --quiet --recursive \
            'git status --porcelain --untracked-files=all' 2>/dev/null); then
            echo "opencode-config-sync: submodule status failed for $src" >&2
            return 1
          fi
          if [ -n "$sub_status" ]; then
            echo "opencode-config-sync: fallback checkout has local submodule changes; use $project for edits" >&2
            return 1
          fi
          return 0
        }

        stage_fallback() {
          local gen=""
          mkdir -p "$dest" "$gens"
          gen=$(mktemp -d "$gens/staging.XXXXXX")
          stage_dir="$gen"
          if ! timeout 120 git clone --recurse-submodules --branch "$branch" \
            ${lib.escapeShellArg cfg.configRepo} "$gen"; then
            echo "opencode-config-sync: config clone failed" >&2
            return 1
          fi
          if ! checkout_ready "$gen"; then
            echo "opencode-config-sync: cloned config checkout is incomplete" >&2
            return 1
          fi
          new_gen="$gen"
          stage_dir=""
          return 0
        }

        publish_fallback() {
          local old_target="" legacy=""
          if [ -L "$dest/repo" ]; then
            old_target=$(readlink -f "$dest/repo" 2>/dev/null || true)
          elif [ -d "$dest/repo" ]; then
            legacy="$gens/legacy.$(date +%s).$$"
            if ! mv "$dest/repo" "$legacy"; then
              echo "opencode-config-sync: could not preserve legacy fallback checkout" >&2
              return 1
            fi
            old_target="$legacy"
          fi
          if ! ln -sfn "$new_gen" "$dest/repo.next" \
            || ! mv -Tf "$dest/repo.next" "$dest/repo"; then
            rm -f "$dest/repo.next"
            if [ -n "$legacy" ] && [ ! -e "$dest/repo" ] && [ -d "$legacy" ]; then
              mv "$legacy" "$dest/repo" 2>/dev/null || true
            fi
            echo "opencode-config-sync: failed to atomically publish fallback checkout" >&2
            return 1
          fi
          previous_repo="$old_target"
          stage_dir=""
          return 0
        }

        rollback_fallback() {
          if [ -n "$previous_repo" ] && [ -e "$previous_repo" ]; then
            if ln -sfn "$previous_repo" "$dest/repo.next" \
              && mv -Tf "$dest/repo.next" "$dest/repo"; then
              rm -rf "$new_gen"
              new_gen=""
              recover_or_restart 1 || true
              return 0
            fi
          fi
          return 1
        }

        cleanup_generations() {
          local current=""
          current=$(readlink -f "$dest/repo" 2>/dev/null || true)
          [ -n "$current" ] || return 0
          for d in "$gens"/*; do
            [ -e "$d" ] || continue
            if [ "$d" != "$current" ]; then
              rm -rf "$d"
            fi
          done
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
            if ! stage_fallback; then
              update_failed=1
            else
              after=$(timeout 60 git -C "$new_gen" rev-parse HEAD 2>/dev/null || true)
              if [ -n "$before" ] && [ "$before" = "$after" ]; then
                rm -rf "$new_gen"
                new_gen=""
              elif ! publish_fallback; then
                rm -rf "$new_gen"
                new_gen=""
                update_failed=1
              elif recover_or_restart 1 && wait_opencode_ready; then
                cleanup_generations
              else
                echo "opencode-config-sync: new config failed readiness; restoring previous generation" >&2
                rollback_fallback
                update_failed=1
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
        if [ -e "$src" ] || [ -L "$src" ]; then
          if [ -L "$src" ] || [ -d "$src/.git" ]; then
            if ! check_clean; then
              exit 1
            fi
          fi
        fi
        if ! stage_fallback; then
          exit 1
        fi
        if ! publish_fallback; then
          rm -rf "$new_gen"
          new_gen=""
          exit 1
        fi
        if ! recover_or_restart 1 || ! wait_opencode_ready; then
          echo "opencode-config-sync: new config failed readiness; restoring previous generation if present" >&2
          rollback_fallback
          exit 1
        fi
        cleanup_generations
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
