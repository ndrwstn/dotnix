# Provision projects into a sandbox from the decrypted per-sandbox age secret.
#
# Each project is a bare repo at <path>/repo.git with one worktree per default
# branch (<path>/master, <path>/dev, ...) that exists upstream. Agents create
# additional worktrees with plain `git worktree add`. Provisioned worktrees
# track their origin/<branch>; the refresh service refreshes remote-tracking
# refs but never moves a local branch or a worktree.
#
# The agenix-decrypted sandbox bundle is the project and deploy-key authority.
# The service installs managed SSH keys and writes /run/sandbox/git-ssh-map;
# the git-ssh wrapper selects the key for any parent repo or submodule from
# that map. The image bakes no per-sandbox data.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.provision;

  # Runtime map written by the service: "host/owner/repo keyfile" per line.
  sshMapFile = "/run/sandbox/git-ssh-map";

  gitSshWrapper = pkgs.writeShellApplication {
    name = "git-ssh";
    runtimeInputs = [ pkgs.openssh pkgs.coreutils pkgs.gnused pkgs.gawk ];
    text = ''
      set -euo pipefail
      for arg in "$@"; do
        if [ "$arg" = "-G" ]; then
          exec ssh "$@"
        fi
      done
      args=("$@")
      last=""
      for arg in "$@"; do last="$arg"; done
      path=$(printf '%s' "$last" | sed -e "s/^[^']*'//" -e "s/'.*$//")
      if [ -z "$path" ] || [ "$path" = "$last" ]; then
        echo "git-ssh: cannot parse repository path from '$last'" >&2
        exit 1
      fi
      path="''${path#/}"
      path="''${path%.git}"
      host=""
      port=""
      skip=0
      expect_port=0
      for arg in "$@"; do
        if [ "$expect_port" -eq 1 ]; then
          port="$arg"
          expect_port=0
          continue
        fi
        if [ "$skip" -eq 1 ]; then
          skip=0
          continue
        fi
        case "$arg" in
          -p)
            expect_port=1
            ;;
          -p?*)
            port="''${arg#-p}"
            ;;
          -i|-o|-l|-F|-J|-c|-E|-S|-b|-w|-D|-I|-L|-m|-O|-Q|-R|-W|-e)
            skip=1
            ;;
          -*)
            ;;
          *)
            host="$arg"
            break
            ;;
        esac
      done
      host="''${host#*@}"
      host=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
      if [ -z "$host" ]; then
        echo "git-ssh: cannot parse destination host" >&2
        exit 1
      fi
      ipv6=0
      case "$host" in
        \[*\])
          host="''${host#\[}"
          host="''${host%\]}"
          ipv6=1
          ;;
        *:*:*)
          ipv6=1
          ;;
      esac
      if [ "$ipv6" -eq 1 ]; then
        host="[$host]"
      fi
      if [ -n "$port" ]; then
        case "$host" in
          \[*\])
            host="$host:$port"
            ;;
          *:*) ;;
          *)
            host="$host:$port"
            ;;
        esac
      fi
      map=${lib.escapeShellArg sshMapFile}
      if [ ! -r "$map" ]; then
        echo "git-ssh: missing $map" >&2
        exit 1
      fi
      key=$(awk -v k="$host/$path" '$1 == k { print $2; exit }' "$map")
      if [ -z "$key" ]; then
        echo "git-ssh: no deploy key for '$host/$path'" >&2
        exit 1
      fi
      exec ssh -i "$HOME/.ssh/$key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new "$@"
    '';
  };

  keyInstall = ''
    secret=${lib.escapeShellArg cfg.secretFile}
    if [ ! -r "$secret" ]; then
      echo "sandbox-projects: decrypted sandbox secret is not available at '$secret'" >&2
      exit 1
    fi

    if ! jq -e --arg host "$host" '
      .name == $host and
      (.deploy_keys | type == "object") and
      all(.deploy_keys[];
        (.private_key | type == "string" and length > 0) and
        (.repo | type == "string" and length > 0)) and
      (.projects | type == "array")
    ' "$secret" >/dev/null; then
      echo "sandbox-projects: invalid credentials for host '$host'" >&2
      exit 1
    fi

    normalize_repo() {
      local repo="$1" host_part path_part rest port_part
      case "$repo" in
        ssh://*)
          rest="''${repo#ssh://}"
          host_part="''${rest%%/*}"
          host_part="''${host_part#*@}"
          path_part="''${rest#*/}"
          ;;
        *@\[*\]:*)
          rest="''${repo#*@}"
          path_part="''${rest#*\]:}"
          host_part="''${rest%:*}"
          host_part="''${host_part#\[}"
          host_part="''${host_part%\]}"
          ;;
        *@*:*)
          host_part="''${repo#*@}"
          host_part="''${host_part%%:*}"
          path_part="''${repo#*:}"
          ;;
        *:*)
          host_part="''${repo%%:*}"
          host_part="''${host_part#*@}"
          path_part="''${repo#*:}"
          ;;
        *)
          return 1
          ;;
      esac
      host_part=$(printf '%s' "$host_part" | tr '[:upper:]' '[:lower:]')
      case "$host_part" in
        \[*\]:*)
          port_part="''${host_part##*\]:}"
          host_part="''${host_part#\[}"
          host_part="''${host_part%%\]:*}"
          host_part="[$host_part]:$port_part"
          ;;
        \[*\])
          host_part="''${host_part#\[}"
          host_part="''${host_part%\]}"
          host_part="[$host_part]"
          ;;
        *:*:*)
          host_part="[$host_part]"
          ;;
      esac
      path_part="''${path_part#/}"
      path_part="''${path_part%.git}"
      printf '%s/%s\n' "$host_part" "$path_part"
    }

    staging=$(mktemp -d "$keydir/.sandbox-staging.XXXXXX")
    trap 'rm -rf "$staging"' EXIT
    map_stage="$staging/git-ssh-map"
    : > "$map_stage"
    new_keys=""

    for name in $(jq -r '.deploy_keys | keys[]' "$secret"); do
      generic="''${name#"$host"-}"
      case "$generic" in
        ""|*/*|.|..)
          echo "sandbox-projects: invalid deploy key filename for '$name'" >&2
          exit 1
          ;;
      esac
      if [ -e "$staging/$generic" ]; then
        echo "sandbox-projects: duplicate deploy key filename '$generic'" >&2
        exit 1
      fi
      jq -er --arg key "$name" \
        '.deploy_keys[$key].private_key | select(type == "string")' "$secret" > "$staging/$generic"
      chmod 600 "$staging/$generic"
      if ! ${pkgs.openssh}/bin/ssh-keygen -y -P "" -f "$staging/$generic" >/dev/null 2>&1; then
        echo "sandbox-projects: invalid private key for deploy key '$name'" >&2
        exit 1
      fi
      new_keys="$new_keys $generic"
      repo=$(jq -r --arg key "$name" '.deploy_keys[$key].repo // empty' "$secret")
      if ! map_key=$(normalize_repo "$repo"); then
        echo "sandbox-projects: invalid repository '$repo' for deploy key '$name'" >&2
        exit 1
      fi
      printf '%s %s\n' "$map_key" "$generic" >> "$map_stage"
    done

    map=${lib.escapeShellArg sshMapFile}
    map_tmp="$map.tmp"
    managed_file=${lib.escapeShellArg cfg.managedKeysFile}
    old_keys=""
    if [ -r "$managed_file" ]; then
      old_keys=$(cat "$managed_file")
    fi

    # Everything staged and validated; now replace live state.
    for generic in $new_keys; do
      mv -f "$staging/$generic" "$keydir/$generic"
    done
    for old in $old_keys; do
      case " $new_keys " in
        *" $old "*) ;;
        *) rm -f "$keydir/$old" ;;
      esac
    done
    cp "$map_stage" "$map_tmp"
    if [ -n "$new_keys" ]; then
      printf '%s\n' "$new_keys" > "$managed_file.tmp"
    else
      : > "$managed_file.tmp"
    fi
    chmod 600 "$managed_file.tmp"
    mv -f "$map_tmp" "$map"
    mv -f "$managed_file.tmp" "$managed_file"
  '';

  refreshScript = pkgs.writeShellScript "sandbox-projects-refresh" ''
    set -eu
    umask 077
    export GIT_TERMINAL_PROMPT=0
    mode="''${1:-refresh}"
    host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
    host=$(printf '%s' "$host" | cut -d. -f1)
    status_file=${lib.escapeShellArg cfg.statusFile}
    : > "$status_file"
    record_failure() {
      printf '%s\n' "$1" >> "$status_file"
    }
    run_git() {
      ${pkgs.coreutils}/bin/timeout 60 ${pkgs.git}/bin/git "$@"
    }

    secret=${lib.escapeShellArg cfg.secretFile}
    if [ ! -r "$secret" ]; then
      record_failure "missing decrypted sandbox secret for $host"
      echo "sandbox-projects-refresh: missing sandbox secret for host '$host'" >&2
      exit 1
    fi
    if ! jq -e --arg host "$host" '
      .name == $host and
      (.projects | type == "array") and
      all(.projects[];
        (.name | type == "string") and
        (.repo | type == "string") and
        (.path | type == "string") and
        ((.branches // ["master", "dev"]) | type == "array"))
    ' "$secret" >/dev/null; then
      record_failure "invalid project manifest for $host"
      echo "sandbox-projects-refresh: invalid project manifest for host '$host'" >&2
      exit 1
    fi

    provision_branch() {
      local branch="$1"
      local wt="$project_root/''${branch}"
      if [ ! -e "$wt/.git" ]; then
        if run_git -C "$repo_dir" show-ref --verify --quiet "refs/heads/''${branch}"; then
          run_git -C "$repo_dir" worktree add "$wt" "''${branch}" \
            || { echo "sandbox-projects: worktree add failed for ''${project_name}:''${branch}" >&2; record_failure "worktree add failed for ''${project_name}:''${branch}"; }
        elif run_git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/''${branch}"; then
          run_git -C "$repo_dir" worktree add -b "''${branch}" "$wt" "origin/''${branch}" \
            || { echo "sandbox-projects: worktree add failed for ''${project_name}:''${branch}" >&2; record_failure "worktree add failed for ''${project_name}:''${branch}"; }
        else
          echo "sandbox-projects: branch ''${branch} not found for ''${project_name}; skipping" >&2
        fi
      fi

      if [ -e "$wt/.git" ]; then
        # `clone --bare` materializes every remote head as a local branch, so
        # the worktree is created from a branch that records no upstream. Point
        # it at its origin counterpart so status, pull, and push work.
        if [ -z "$(run_git -C "$repo_dir" config --get "branch.''${branch}.remote")" ] \
          && run_git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/''${branch}"; then
          run_git -C "$repo_dir" branch --set-upstream-to="origin/''${branch}" "''${branch}" \
            || { echo "sandbox-projects: could not set upstream for ''${project_name}:''${branch}" >&2; record_failure "could not set upstream for ''${project_name}:''${branch}"; }
        fi

        run_git -C "$wt" submodule update --init --recursive \
          || { echo "sandbox-projects: submodule update failed for ''${project_name}:''${branch}" >&2; record_failure "submodule update failed for ''${project_name}:''${branch}"; }
      fi
    }

    while IFS= read -r project_json; do
      project_name=$(printf '%s' "$project_json" | jq -r '.name')
      project_repo=$(printf '%s' "$project_json" | jq -r '.repo')
      project_root=$(printf '%s' "$project_json" | jq -r '.path')
      repo_dir="$project_root/repo.git"

      if [ ! -d "$repo_dir" ]; then
        echo "sandbox-projects: cloning bare ''${project_name}"
        GIT_SSH_COMMAND=${lib.escapeShellArg "${gitSshWrapper}/bin/git-ssh"} \
          run_git clone --bare "$project_repo" "$repo_dir" \
          || { echo "sandbox-projects: bare clone failed for ''${project_name}" >&2; record_failure "bare clone failed for ''${project_name}"; }
      fi

      if [ ! -d "$repo_dir" ]; then
        record_failure "missing repository for ''${project_name}"
      fi

      if [ -d "$repo_dir" ]; then
        existing_repo=$(run_git -C "$repo_dir" remote get-url origin 2>/dev/null || true)
        if [ "$existing_repo" != "$project_repo" ]; then
          echo "sandbox-projects: origin mismatch for ''${project_name}: existing '$existing_repo' != manifest '$project_repo'" >&2
          record_failure "origin mismatch for ''${project_name}"
          continue
        fi
        run_git -C "$repo_dir" config core.sshCommand ${lib.escapeShellArg "${gitSshWrapper}/bin/git-ssh"}

        # `clone --bare` records no fetch refspec, so the repo has no origin/*
        # refs and nothing can track an upstream. Install the standard layout so
        # `git fetch` maintains remote-tracking branches.
        run_git -C "$repo_dir" config --replace-all remote.origin.fetch \
          '+refs/heads/*:refs/remotes/origin/*'

        # Refresh origin/*. A fetch only moves remote-tracking refs; it never
        # moves a local branch or a worktree.
        run_git -C "$repo_dir" fetch origin --prune \
          || { echo "sandbox-projects: fetch failed for ''${project_name}" >&2; record_failure "fetch failed for ''${project_name}"; }

        while IFS= read -r branch; do
          [ -n "$branch" ] || continue
          provision_branch "$branch"
        done < <(printf '%s' "$project_json" | jq -r '(.branches // ["master", "dev"])[]')
      fi
    done < <(jq -c '.projects[]' "$secret")

    if [ -s "$status_file" ]; then
      echo "sandbox-projects-refresh: completed with errors; see $status_file" >&2
      if [ "$mode" = "enroll" ]; then
        exit 1
      fi
    else
      printf 'ok\n' > "$status_file"
    fi
  '';
in
{
  options.sandbox.provision = {
    enable = lib.mkEnableOption "provision projects by CloudInit hostname";

    user = lib.mkOption {
      type = lib.types.str;
      default = "austin";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "projects";
    };

    keyDir = lib.mkOption {
      type = lib.types.str;
      default = "/home/austin/.ssh";
    };

    hostnameFile = lib.mkOption {
      type = lib.types.str;
      default = "/proc/sys/kernel/hostname";
    };

    secretFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/agenix/opencode-sandbox";
      description = "Decrypted sandbox bundle path provided by agenix (containing name, projects, and deploy keys).";
    };

    secretSourceFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Encrypted age source file; changes trigger a reinstall of managed deploy keys.";
    };

    statusFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/sandbox/projects-status";
      description = "Runtime status file recording project refresh failures; 'ok' on full success.";
    };

    managedKeysFile = lib.mkOption {
      type = lib.types.str;
      default = "/persist/sandbox/managed-keys";
      description = "Manifest of deploy-key filenames managed under the SSH key directory.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Keep the runtime map/status directory independent of the installer's
    # service lifecycle so a rejected restart cannot remove the active map.
    systemd.tmpfiles.rules = [
      "d /run/sandbox 0755 ${cfg.user} ${cfg.group} -"
    ];

    assertions = [
      {
        assertion = lib.hasPrefix "/run/agenix/" cfg.secretFile;
        message = "sandbox.provision.secretFile must be the decrypted agenix secret path under /run/agenix.";
      }
      {
        assertion = lib.hasPrefix "/persist/sandbox/" cfg.managedKeysFile;
        message = "sandbox.provision.managedKeysFile must be under /persist/sandbox.";
      }
    ];

    systemd.services.sandbox-projects = {
      description = "Install sandbox credentials and managed SSH deploy keys";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "cloud-final.service" ];
      wants = [ "network-online.target" "cloud-final.service" ];
      restartTriggers =
        lib.optional (cfg.secretSourceFile != null) cfg.secretSourceFile;
      path = [ pkgs.coreutils pkgs.jq pkgs.openssh gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
      };
      script = ''
        set -eu
        umask 077
        keydir=${lib.escapeShellArg cfg.keyDir}
        host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
        host=$(printf '%s' "$host" | cut -d. -f1)
        mkdir -p "$keydir"

        ${keyInstall}
      '';
    };

    systemd.services.sandbox-projects-refresh = {
      description = "Refresh sandbox project worktrees and submodules";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" "sandbox-projects.service" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.gawk pkgs.gnused pkgs.jq gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
        TimeoutStartSec = "180";
      };
      script = "exec ${refreshScript} refresh";
    };

    systemd.services.sandbox-projects-enroll = {
      description = "Initial sandbox project enrollment";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" "sandbox-projects.service" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.gawk pkgs.gnused pkgs.jq gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
        TimeoutStartSec = "240";
      };
      script = "exec ${refreshScript} enroll";
    };

    systemd.timers.sandbox-projects-refresh = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnCalendar = "hourly";
        Unit = "sandbox-projects-refresh.service";
      };
    };

    # Stable path for core.sshCommand in the Home Manager git settings and for
    # the OpenCode config clone.
    environment.systemPackages = [ gitSshWrapper ];
  };
}
