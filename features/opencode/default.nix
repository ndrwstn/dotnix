# Reusable OpenCode v2 server feature for NixOS guests.
{ config, lib, pkgs, opencode, ... }:

let
  cfg = config.features.opencode;
  serviceUser = cfg.user;
  serviceHome =
    if serviceUser == "opencode" then "/var/lib/opencode" else "/home/${serviceUser}";
  createOpenCodeUser = serviceUser == "opencode";
  servicePort = 4096;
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
      local pending="$dest/.opencode-config-pending" pending_cand=""
      if [ -f "$pending" ]; then
        {
          IFS= read -r _ || true
          IFS= read -r pending_cand || true
        } < "$pending"
      fi
      if [ -d "$project" ] && checkout_ready "$project"; then
        printf '%s\n' "$project"
      elif [ -d "$dest/repo/.git" ] && checkout_ready "$dest/repo" \
        && { [ -z "$pending_cand" ] \
          || [ "$(readlink -f "$dest/repo" 2>/dev/null || true)" \
            != "$(readlink -f "$pending_cand" 2>/dev/null || true)" ]; }; then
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

    gitSshCommand = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Optional GIT_SSH_COMMAND/core.sshCommand override. Set this only on
        configurations that install the sandbox git-ssh wrapper; the generic
        template leaves it unset.
      '';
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
        for pair in \
          "opencode.json:config.json" \
          "AGENTS.md:instructions.md" \
          "cli.json:cli.json" \
          "agents:agents" \
          "skills:skills" \
          "themes:themes"
        do
          link="$dest/''${pair%%:*}"
          if { [ -e "$link" ] || [ -L "$link" ]; } && [ ! -L "$link" ]; then
            echo "opencode-config: refusing to replace non-symlink $link" >&2
            exit 1
          fi
        done
        for pair in \
          "opencode.json:config.json" \
          "AGENTS.md:instructions.md" \
          "cli.json:cli.json" \
          "agents:agents" \
          "skills:skills" \
          "themes:themes"
        do
          link="$dest/''${pair%%:*}"
          target="$src/''${pair#*:}"
          if [ -L "$link" ] && [ "$(readlink "$link")" = "$target" ]; then
            continue
          fi
          tmp="$dest/.link.tmp.$$"
          rm -f "$tmp"
          ln -s "$target" "$tmp"
          if ! mv -Tf "$tmp" "$link"; then
            rm -f "$tmp"
            exit 1
          fi
        done
      '';
    };

    # Fallback config checkout is pull-only and disposable. Explicit
    # provisioning/repair creates it once; user edits belong in the editable
    # /projects/opencode/master worktree. There is no automatic sync timer and
    # this unit does not activate or restart running services.
    systemd.services.opencode-config-provision = {
      description = "Create the disposable fallback OpenCode config repository if needed";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils ];
      environment = {
        GIT_TERMINAL_PROMPT = "0";
      } // lib.optionalAttrs (cfg.gitSshCommand != null) {
        GIT_SSH_COMMAND = cfg.gitSshCommand;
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
        target="$dest/repo"
        src=""
        stage_dir=""
        cleanup() {
          if [ -n "$stage_dir" ]; then
            rm -rf "$stage_dir"
          fi
        }
        trap cleanup EXIT
        ${configSourceSelector}

        if [ -L "$gens" ]; then
          echo "opencode-config-provision: refusing symlinked generations directory" >&2
          exit 1
        fi

        # Clean up the candidate marker from the previous atomic-publish helper.
        # Only a canonical direct child of gens/ may be removed.
        if [ -f "$pending" ]; then
          cand=""
          {
            IFS= read -r _ || true
            IFS= read -r cand || true
          } < "$pending"
          if [ -n "$cand" ]; then
            gens_canon=$(realpath -m -- "$gens" 2>/dev/null || true)
            cand_canon=$(realpath -m -- "$cand" 2>/dev/null || true)
            cand_parent=$(dirname -- "$cand_canon" 2>/dev/null || true)
            cand_base=$(basename -- "$cand_canon" 2>/dev/null || true)
            if [ -n "$gens_canon" ] && [ -n "$cand_canon" ] \
              && [ "$cand_parent" = "$gens_canon" ] \
              && [ ! -L "$cand" ] && [ ! -L "$cand_canon" ] \
              && { [ ! -e "$cand_canon" ] || [ -d "$cand_canon" ]; }; then
              case "$cand_base" in
                gen.*)
                  if [ -L "$target" ] \
                    && [ "$(readlink -f "$target" 2>/dev/null || true)" = "$(readlink -f "$cand_canon" 2>/dev/null || true)" ]; then
                    rm -f "$target"
                  fi
                  if [ -d "$cand_canon" ]; then
                    rm -rf "$cand_canon"
                  fi
                  ;;
                *)
                  echo "opencode-config-provision: ignoring invalid pending candidate" >&2
                  ;;
              esac
            else
              echo "opencode-config-provision: ignoring invalid pending candidate" >&2
            fi
          fi
          rm -f "$pending"
        fi

        if select_config_source "$dest" "$project" >/dev/null; then
          exit 0
        fi

        # No ready checkout: create the fallback once and never replace an
        # existing checkout implicitly. Removal/recreation is an explicit
        # repair action.
        if [ -e "$target" ] || [ -L "$target" ]; then
          echo "opencode-config-provision: existing fallback at $target is not usable; remove it explicitly to recreate" >&2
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
        # The candidate is complete and validated before publishing. Publish
        # the symlink atomically; a crash before the rename leaves no target,
        # and a crash after it leaves a complete checkout selected.
        stage_dir=""
        rm -f "$dest/repo.next"
        if ! ln -s "$gen" "$dest/repo.next" \
          || ! mv -Tf "$dest/repo.next" "$target"; then
          rm -f "$dest/repo.next"
          rm -rf "$gen"
          echo "opencode-config-provision: failed to publish fallback checkout" >&2
          exit 1
        fi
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
        ExecStart = "${opencode}/bin/opencode serve --service --hostname 0.0.0.0 --port ${toString servicePort}";
        Restart = "on-failure";
        ReadWritePaths = [ "/projects" serviceHome ];
      } // lib.optionalAttrs createOpenCodeUser {
        StateDirectory = "opencode";
        StateDirectoryMode = "0750";
      };
    };

    # One-time provisioning action: not wanted or started by boot. A switch
    # does not apply passwords.opencode; the controller/operator must run this
    # unit deliberately after the per-sandbox switch and after any bundle
    # password change. It restarts the server because changing the managed
    # service setting stops it, then verifies the unit is active. The
    # controller must still perform its final authenticated access/pairing
    # check.
    systemd.services.opencode-provision = lib.mkIf (cfg.passwordSecretFile != null) {
      description = "Provision OpenCode service password from the sandbox secret";
      path = [ pkgs.coreutils pkgs.curl pkgs.jq ];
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
        host=$(cat /proc/sys/kernel/hostname)
        host=$(printf '%s' "$host" | cut -d. -f1)
        if ! password=$(jq -er -s --arg host "$host" '
          if length == 1 and
             (.[0] | type == "object") and
             (.[0].name == $host) and
             (.[0].passwords.opencode |
               (type == "string" and length > 0) and
               (explode | all(.[]; . >= 32 and . != 127)))
          then .[0].passwords.opencode
          else error("invalid password")
          end
        ' "$secret" 2>/dev/null); then
          echo "opencode-provision: invalid password or sandbox secret for host '$host'" >&2
          exit 1
        fi
        ${opencode}/bin/opencode service set password "$password"
        unset password
        /run/wrappers/bin/sudo -n /run/current-system/sw/bin/systemctl \
          restart opencode-serve.service
        i=0
        while [ "$i" -lt 20 ]; do
          if /run/current-system/sw/bin/systemctl is-active --quiet opencode-serve.service \
            && ${pkgs.curl}/bin/curl --silent --output /dev/null --max-time 2 \
              http://127.0.0.1:${toString servicePort}/ 2>/dev/null; then
            exit 0
          fi
          i=$((i + 1))
          sleep 1
        done
        echo "opencode-provision: opencode-serve.service did not become ready" >&2
        exit 1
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
          data_dir=${lib.escapeShellArg "${serviceHome}/.local/share/opencode"}
          if [ ! -d "$data_dir" ]; then
            exit 0
          fi
          ${pkgs.findutils}/bin/find "$data_dir" -type f \( -name '*.db' -o -name '*.sqlite' -o -name '*.sqlite3' \) \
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
