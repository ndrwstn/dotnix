# Provision projects into a sandbox on boot, keyed by the hostname CloudInit
# assigns.
#
# Each project is a bare repo at <path>/repo.git with one worktree per default
# branch (<path>/master, <path>/dev, ...) that exists upstream. Agents create
# additional worktrees with plain `git worktree add`. Provisioned worktrees
# track their origin/<branch>; the service refreshes remote-tracking refs at
# boot but never moves a local branch or a worktree.
#
# The encrypted secret is the repo -> deploy-key authority. At boot the service
# writes /run/sandbox/git-ssh-map from the host's secret, and the git-ssh
# wrapper selects the key for any parent repo or submodule (on any host) from
# that map. Submodule paths come from each repository's .gitmodules.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.provision;

  # Runtime map written by the service: "owner/repo keyfile" per line.
  sshMapFile = "/run/sandbox/git-ssh-map";

  gitSshWrapper = pkgs.writeShellApplication {
    name = "git-ssh";
    runtimeInputs = [ pkgs.openssh pkgs.coreutils pkgs.gnused pkgs.gawk ];
    text = ''
      set -euo pipefail
      last=""
      for arg in "$@"; do last="$arg"; done
      path=$(printf '%s' "$last" | sed -e "s/^[^']*'//" -e "s/'.*$//")
      if [ -z "$path" ] || [ "$path" = "$last" ]; then
        echo "git-ssh: cannot parse repository path from '$last'" >&2
        exit 1
      fi
      path="''${path%.git}"
      map=${lib.escapeShellArg sshMapFile}
      if [ ! -r "$map" ]; then
        echo "git-ssh: missing $map" >&2
        exit 1
      fi
      key=$(awk -v p="$path" '$1 == p || $1 == p".git" { print $2; exit }' "$map")
      if [ -z "$key" ]; then
        echo "git-ssh: no deploy key for '$path'" >&2
        exit 1
      fi
      exec ssh -i "$HOME/.ssh/$key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new "$@"
    '';
  };

  branchLines = project: branch: ''
    wt="$project_root/${branch}"
    if [ ! -e "$wt/.git" ]; then
      if git -C "$repo_dir" show-ref --verify --quiet "refs/heads/${branch}"; then
        git -C "$repo_dir" worktree add "$wt" "${branch}" \
          || echo "sandbox-projects: worktree add failed for ${project.name}:${branch}" >&2
      elif git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/${branch}"; then
        git -C "$repo_dir" worktree add -b "${branch}" "$wt" "origin/${branch}" \
          || echo "sandbox-projects: worktree add failed for ${project.name}:${branch}" >&2
      else
        echo "sandbox-projects: branch ${branch} not found for ${project.name}; skipping" >&2
      fi
    fi

    if [ -e "$wt/.git" ]; then
      # `clone --bare` materializes every remote head as a local branch, so
      # the worktree is created from a branch that records no upstream. Point
      # it at its origin counterpart so status, pull, and push work.
      if [ -z "$(git -C "$repo_dir" config --get "branch.${branch}.remote")" ] \
        && git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/${branch}"; then
        git -C "$repo_dir" branch --set-upstream-to="origin/${branch}" "${branch}" \
          || echo "sandbox-projects: could not set upstream for ${project.name}:${branch}" >&2
      fi

      git -C "$wt" submodule update --init --recursive \
        || echo "sandbox-projects: submodule update failed for ${project.name}:${branch}" >&2
    fi
  '';

  projectLines = project: ''
    project_root=${lib.escapeShellArg project.path}
    repo_dir="$project_root/repo.git"

    if [ ! -d "$repo_dir" ]; then
      echo "sandbox-projects: cloning bare ${project.name}"
      GIT_SSH_COMMAND=${lib.escapeShellArg "${gitSshWrapper}/bin/git-ssh"} \
        git clone --bare ${lib.escapeShellArg project.repo} "$repo_dir" \
        || echo "sandbox-projects: bare clone failed for ${project.name}" >&2
    fi

    if [ -d "$repo_dir" ]; then
      git -C "$repo_dir" config core.sshCommand ${lib.escapeShellArg "${gitSshWrapper}/bin/git-ssh"}

      # `clone --bare` records no fetch refspec, so the repo has no origin/*
      # refs and nothing can track an upstream. Install the standard layout so
      # `git fetch` maintains remote-tracking branches.
      git -C "$repo_dir" config --replace-all remote.origin.fetch \
        '+refs/heads/*:refs/remotes/origin/*'

      # Refresh origin/* on every boot. A fetch only moves remote-tracking
      # refs; it never moves a local branch or a worktree.
      git -C "$repo_dir" fetch origin --prune \
        || echo "sandbox-projects: fetch failed for ${project.name}" >&2
    fi

    ${lib.concatMapStringsSep "\n" (branchLines project) project.branches}
  '';

  hostCase = lib.concatStringsSep "\n" (lib.mapAttrsToList
    (host: hostCfg: ''
      ${host})
        ${lib.concatMapStringsSep "\n" projectLines hostCfg.projects}
        ;;
    '')
    cfg.hosts);

  keyInstall = lib.optionalString (cfg.keySecretFile != null) ''
    secret=""
    identity=${lib.escapeShellArg cfg.identityFile}
    if [ -r "$identity" ]; then
      secret=$(mktemp)
      trap 'rm -f "$secret"' EXIT
      age -d -i "$identity" ${lib.escapeShellArg cfg.keySecretFile} > "$secret"
    else
      echo "sandbox-projects: no identity at $identity; skipping key install" >&2
    fi

    map=${lib.escapeShellArg sshMapFile}
    : > "$map"

    if [ -n "$secret" ] && [ -r "$secret" ]; then
      for name in $(jq -r --arg host "$host" '.[$host] // {} | keys[]' "$secret"); do
        generic="''${name#"$host"-}"
        jq -r --arg host "$host" --arg key "$name" '.[$host][$key].private_key' "$secret" > "$keydir/$generic"
        chmod 600 "$keydir/$generic"
        repo=$(jq -r --arg host "$host" --arg key "$name" '.[$host][$key].repo // empty' "$secret")
        if [ -n "$repo" ]; then
          printf '%s %s\n' "$repo" "$generic" >> "$map"
        fi
      done
    fi
  '';

  itemType = lib.types.submodule {
    options = {
      name = lib.mkOption { type = lib.types.str; };
      repo = lib.mkOption { type = lib.types.str; };
      path = lib.mkOption { type = lib.types.str; };
      branches = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "master" "dev" ];
        description = "Default worktrees to create when the branch exists upstream.";
      };
    };
  };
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

    identityFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/age/identity.key";
    };

    keySecretFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime path to the encrypted age file mapping hostname -> deploy keys.";
    };

    hosts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.projects = lib.mkOption {
          type = lib.types.listOf itemType;
          default = [ ];
        };
      });
      default = { };
      description = "Hostname -> projects registry, keyed by the CloudInit name.";
    };
  };

  config = lib.mkIf (cfg.enable && cfg.hosts != { }) {
    systemd.services.sandbox-projects = {
      description = "Provision sandbox projects for the CloudInit hostname";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "cloud-final.service" ];
      wants = [ "network-online.target" "cloud-final.service" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.jq pkgs.age gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
        RuntimeDirectory = "sandbox";
        RuntimeDirectoryMode = "0755";
      };
      script = ''
        set -eu
        export GIT_TERMINAL_PROMPT=0
        keydir=${lib.escapeShellArg cfg.keyDir}
        host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
        host=$(printf '%s' "$host" | cut -d. -f1)
        mkdir -p "$keydir"

        ${keyInstall}

        case "$host" in
        ${hostCase}
        *)
          echo "sandbox-projects: no provisioning config for host '$host'" >&2
          ;;
        esac
      '';
    };

    # Stable path for core.sshCommand in the Home Manager git settings and for
    # the OpenCode config clone.
    environment.systemPackages = [ gitSshWrapper ];
  };
}
