# Sandbox template secret wiring.
#
# The template ships one age identity, injected at image build time via
# SANDBOX_TEMPLATE_KEY (never committed). The provisioning service decrypts the
# sandbox secret with it at multi-user, after /etc is populated. This avoids
# agenix's activation-script timing, which runs before /etc exists.
{ lib, ... }:

let
  templateKey = builtins.getEnv "SANDBOX_TEMPLATE_KEY";
in
{
  # Present only in images built with the template key. A plain `nix flake
  # check` evaluates without it and omits the identity.
  environment.etc."age/identity.key" = lib.mkIf (templateKey != "") {
    source = builtins.toFile "sandbox-age-identity" templateKey;
    mode = "0400";
    user = "austin";
    group = "users";
  };

  # Put the encrypted secret in the system closure so the provisioning service
  # can read it at runtime. Referencing it only as a string would not add it.
  environment.etc."sandbox/secrets.age".source = ../../sandbox/secrets.age;
}
