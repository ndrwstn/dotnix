# Testosterone test sandbox: generic OpenCode template plus its normal age secrets.
{ config, lib, ... }:

{
  imports = [ ../opencode/configuration.nix ../opencode/browse-client.nix ];

  # Clones decrypt their sandbox secrets with the per-clone host key delivered
  # by cloud-init and persisted on the durable disk. The host key must already
  # exist at this path before first activation of this per-host generation:
  # agenix activation runs before cloud-init on boot, so a fresh clone must
  # boot the generic template and finish cloud-init before switching here.
  age.identityPaths = lib.mkForce [
    "/persist/etc/ssh/ssh_host_ed25519_key"
  ];

  age.secrets."opencode-sandbox" = {
    file = ../../secrets/sandbox/opencode-testosterone.age;
    owner = "austin";
    group = "projects";
    mode = "0400";
  };

  sandbox.provision = {
    enable = true;
    secretFile = config.age.secrets."opencode-sandbox".path;
    secretSourceFile = ../../secrets/sandbox/opencode-testosterone.age;
  };

  features.opencode.user = "austin";
  features.opencode.gitSshCommand = "/run/current-system/sw/bin/git-ssh";
  features.opencode.passwordSecretFile =
    config.age.secrets."opencode-sandbox".path;
  opencodeTemplate.gitSshCommand = "/run/current-system/sw/bin/git-ssh";
}
