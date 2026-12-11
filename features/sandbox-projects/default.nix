# Provision projects into a sandbox on boot, keyed by the hostname CloudInit
# assigns.
#
# Each project is a bare repo at <path>/repo.git with one worktree per default
# branch (<path>/master, <path>/dev, ...) that exists upstream. Agents create
# additional worktrees with plain `git worktree add`.
#
# Git stores submodule git dirs per worktree, and a new worktree clones them
# before any per-submodule config exists. To keep that automatic, the bare repo
# uses one internal ssh wrapper as core.sshCommand; it selects the deploy key
# from the repository path for both parent repos and submodules.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.provision;

  keyPath = key: "${cfg.keyDir}/${key}";

  sshCommand = key:
    "ssh -i ${keyPath key} -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new";

  gitSsh = key: "GIT_SSH_COMMAND=${lib.escapeShellArg (sshCommand key)}";

  # "git@host:owner/repo.git" -> "owner/repo.git"
  repoPath = repo: lib.last (lib.splitString ":" repo);

  # The opencode skill submodules follow this repo/key naming convention.
  submoduleRepoFromKey = key:
    if lib.hasPrefix "gitea-opencode-skill-" key then
      "austin/opencode-skill-${lib.removePrefix "gitea-opencode-skill-" key}.git"
    else
      null;

  allProjects = lib.concatMap (host: host.projects) (lib.attrValues cfg.hosts);
  parentMap = lib.listToAttrs (map (p: { name = repoPath p.repo; value = p.key; }) allProjects);
  submoduleKeys = lib.unique (lib.concatMap (p: lib.attrValues p.submoduleKeys) allProjects);
  submoduleMap = lib.listToAttrs (lib.concatMap
    (key:
      let repo = submoduleRepoFromKey key;
      in lib.optional (repo != null) { name = repo; value = key; })
    submoduleKeys);
  repoMap = parentMap // submoduleMap;

  repoCases = lib.concatStringsSep "\n" (lib.mapAttrsToList
    (repo: key: ''
      ${repo})
        key=${lib.escapeShellArg key}
        ;;
    '')
    repoMap);

  # One ssh entrypoint for every worktree/submodule. Git passes the remote
  # command (git-upload-pack 'owner/repo.git') as the final argument.
  gitSshWrapper = pkgs.writeShellApplication {
    name = "git-ssh";
    runtimeInputs = [ pkgs.openssh pkgs.coreutils ];
    text = ''
      set -euo pipefail
      last=""
      for arg in "$@"; do last="$arg"; done
      path=$(printf '%s' "$last" | sed -e "s/^[^']*'//" -e "s/'.*$//")
      case "$path" in
        ${repoCases}
        *)
          echo "git-ssh: no deploy key for '$path'" >&2
          exit 1
          ;;
      esac
      exec ssh -i "$HOME/.ssh/$key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new "$@"
    '';
  };

  submoduleLine = project: ''
    git -C "$wt" submodule update --init --recursive \
      || echo "sandbox-projects: submodule update failed for ${project.name}" >&2
  '';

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

    ${lib.optionalString (project.submoduleKeys != { }) ''
      if [ -e "$wt/.git" ]; then
        ${submoduleLine project}
      fi
    ''}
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

    if [ -n "$secret" ] && [ -r "$secret" ]; then
      for name in $(jq -r --arg host "$host" '.[$host] // {} | keys[]' "$secret"); do
        generic="''${name#"$host"-}"
        jq -r --arg host "$host" --arg key "$name" '.[$host][$key].private_key' "$secret" > "$keydir/$generic"
        chmod 600 "$keydir/$generic"
      done
    fi
  '';

  itemType = lib.types.submodule {
    options = {
      name = lib.mkOption { type = lib.types.str; };
      repo = lib.mkOption { type = lib.types.str; };
      path = lib.mkOption { type = lib.types.str; };
      key = lib.mkOption {
        type = lib.types.str;
        description = "Generic deploy-key file name under keyDir.";
      };
      branches = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "master" "dev" ];
        description = "Default worktrees to create when the branch exists upstream.";
      };
      submoduleKeys = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Map of submodule path to generic deploy-key file name.";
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
      };
      script = ''
        set -eu
        export GIT_TERMINAL_PROMPT=0
        keydir=${lib.escapeShellArg cfg.keyDir}
        host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
        host=$(printf '%s' "$host" | cut -d. -f1)
        mkdir -p "$keydir"

        # Global key selection is configured in the Home Manager git settings
        # (core.sshCommand -> /run/current-system/sw/bin/git-ssh).

        ${keyInstall}

        case "$host" in
        ${hostCase}
        *)
          echo "sandbox-projects: no provisioning config for host '$host'" >&2
          ;;
        esac
      '';
    };

    # Stable path for core.sshCommand in the Home Manager git settings.
    environment.systemPackages = [ gitSshWrapper ];
  };
}
