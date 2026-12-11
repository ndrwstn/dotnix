# Provision projects into a sandbox on boot, keyed by the hostname CloudInit
# assigns.
#
# The flake bakes a hostname -> projects registry (sandbox/hosts.nix) and the
# encrypted sandbox secret. At multi-user the service reads the hostname,
# decrypts the secret with the template identity, installs only that host's
# deploy keys, and clones. There is no controller step.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.provision;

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

  # One case arm per known hostname. The runtime hostname comes from CloudInit.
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
      age -d -i "$identity" ${lib.escapeShellArg (toString cfg.keySecretFile)} > "$secret"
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
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.jq pkgs.age ];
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

        ${keyInstall}

        case "$host" in
        ${hostCase}
        *)
          echo "sandbox-projects: no provisioning config for host '$host'" >&2
          ;;
        esac
      '';
    };
  };
}
