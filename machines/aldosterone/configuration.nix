# Aldosterone sandbox: generic OpenCode template plus its normal age secrets.
{ config, lib, ... }:

{
  imports = [ ../opencode/configuration.nix ];

  # Clones decrypt their sandbox secrets with the per-clone host key delivered
  # by cloud-init and persisted on the durable disk.
  age.identityPaths = lib.mkForce [
    "/persist/etc/ssh/ssh_host_ed25519_key"
  ];

  age.secrets."opencode-sandbox" = {
    file = ../../secrets/sandbox/opencode-aldosterone.age;
    owner = "austin";
    group = "projects";
    mode = "0400";
  };

  sandbox.provision = {
    enable = true;
    secretFile = config.age.secrets."opencode-sandbox".path;
    secretSourceFile = ../../secrets/sandbox/opencode-aldosterone.age;
  };

  features.opencode.user = "austin";
  features.opencode.passwordSecretFile =
    config.age.secrets."opencode-sandbox".path;
}
