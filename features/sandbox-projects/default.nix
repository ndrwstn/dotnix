# Provision projects into a sandbox on boot.
#
# The project manifest is non-secret and is baked into the image. Per-host
# deploy keys are deliberately *not* baked into the shared template; they are
# delivered to the sandbox separately (see sandbox/provision.sh). The service
# skips a project when its key is missing, so it is safe to run before the keys
# arrive and again after they are installed.
#
# Clone semantics are clone-once: an existing working tree is never pulled,
# reset, or overwritten. That keeps agent changes from being destroyed by a
# reboot. Updates are explicit.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.projects;

  keyPath = key: "${cfg.keyDir}/${key}";

  # The SSH invocation for a deploy key. Used both for the one-shot clone and,
  # persisted as core.sshCommand, for later fetches and pushes.
  sshCommand = key:
    "ssh -i ${keyPath key} -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new";

  gitSsh = key: "GIT_SSH_COMMAND=${lib.escapeShellArg (sshCommand key)}";

  submoduleLines = project:
    lib.concatMapStringsSep "\n"
      (sub: ''
        if [ -f ${lib.escapeShellArg (keyPath sub.key)} ]; then
          ${gitSsh sub.key} git -C ${lib.escapeShellArg project.path} \
            submodule update --init ${lib.escapeShellArg sub.path} || true
          # core.sshCommand is per-repository; the parent's value does not apply
          # to submodule fetches. A submodule's .git is a file, not a directory.
          if [ -e ${lib.escapeShellArg (project.path + "/" + sub.path + "/.git")} ]; then
            git -C ${lib.escapeShellArg (project.path + "/" + sub.path)} \
              config core.sshCommand ${lib.escapeShellArg (sshCommand sub.key)}
          fi
        else
          echo "sandbox-projects: missing submodule key ${sub.key}; skipping ${project.name}:${sub.path}" >&2
        fi
      '')
      (lib.mapAttrsToList (path: key: { inherit path key; }) project.submoduleKeys);

  projectLines = project: ''
    if [ -d ${lib.escapeShellArg (project.path + "/.git")} ]; then
      echo "sandbox-projects: ${project.name} already present, skipping clone"
    elif [ ! -f ${lib.escapeShellArg (keyPath project.key)} ]; then
      echo "sandbox-projects: missing key ${project.key}; skipping ${project.name}" >&2
    else
      echo "sandbox-projects: cloning ${project.name}"
      ${gitSsh project.key} git clone --no-recurse-submodules \
        ${lib.escapeShellArg project.repo} ${lib.escapeShellArg project.path} \
        || echo "sandbox-projects: clone failed for ${project.name}" >&2
    fi

    ${lib.optionalString (project.submoduleKeys != { }) ''
      if [ -d ${lib.escapeShellArg (project.path + "/.git")} ]; then
        ${submoduleLines project}
      fi
    ''}

    # Persist the key selection so later fetches and pushes inside the repo use
    # the right deploy key, including for an already-existing working tree.
    if [ -d ${lib.escapeShellArg (project.path + "/.git")} ] \
       && [ -f ${lib.escapeShellArg (keyPath project.key)} ]; then
      git -C ${lib.escapeShellArg project.path} config core.sshCommand \
        ${lib.escapeShellArg (sshCommand project.key)}
    fi
  '';

  itemType = lib.types.submodule {
    options = {
      name = lib.mkOption { type = lib.types.str; };
      repo = lib.mkOption { type = lib.types.str; };
      path = lib.mkOption { type = lib.types.str; };
      key = lib.mkOption {
        type = lib.types.str;
        description = "Deploy-key file name under keyDir.";
      };
      submoduleKeys = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Map of submodule path to deploy-key file name.";
      };
    };
  };
in
{
  options.sandbox.projects = {
    enable = lib.mkEnableOption "provision projects into the sandbox";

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

    items = lib.mkOption {
      type = lib.types.listOf itemType;
      default = [ ];
    };
  };

  config = lib.mkIf (cfg.enable && cfg.items != [ ]) {
    systemd.services.sandbox-projects = {
      description = "Clone sandbox projects";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils ];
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
        ${lib.concatMapStringsSep "\n" projectLines cfg.items}
      '';
    };
  };
}
