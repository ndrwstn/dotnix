# Nix client configuration for the shared fleet builders.
#
# Builder access is bootstrapped manually. In particular, the local host key
# is an agenix decryption identity, not an SSH client credential. The selected
# feature secret supplies the shared client key after its recipients and
# ciphertext have been provisioned.
{ config, lib, pkgs, ... }:
let
  cfg = config.features.remote-builder;

  naphthalene = {
    system = "x86_64-linux";
    sshUser = "austin";
    # The legacy serve protocol leaves `cores` and `max-jobs` to the builder.
    # ssh-ng transmits the client's own values and overwrites them, which
    # makes builder-side tuning impossible.
    protocol = "ssh";
    # Fleet concurrency for this builder. Two derivations at a time, each
    # given three cores by the builder, is the memory budget noted in
    # machines/naphthalene/configuration.nix.
    maxJobs = 2;
    speedFactor = 1;
    supportedFeatures = [ "kvm" ];
    mandatoryFeatures = [ ];
    hostName = "naphthalene.impetuo.us";
    # Nix expects base64 of the complete OpenSSH public-key file.
    publicHostKey = "c3NoLXJzYSBBQUFBQjNOemFDMXljMkVBQUFBREFRQUJBQUFDQVFDbUd0dlBaYUZEZll3ZndOQ010OGNEMVBFOXA5RWYzV3FpZlh6d3hHVmNud2FIUjd3b2FJL1BqOGRSeTdZMlpBdkphZERrSUw5cnpmNThLd3N2UU11UnZ6T3JTK1BGd2xKbFNDdDF3MmJEWWdEV2VzczBoTzdJSVE4MDgxMlFlYkYzS2crK1FVamFHRXJ3bnhhWXB1bDMva2ZHSVlCdGtpL3YySUpDVUhhc3NYOE9nNXBkbGo4UkpQNVNWZnNsRWlkRWNEMEsvTXAvNzBJY05weW9IdjJXNEsrcTJlcmUvZVVqT0hORDZNbStoYXdOay9VU3BPUHBZZGt4amdPejdyM0F4Q0NSUHRSWXNhYldXMkhMaElQUll2bHF5dmJWamRJQXEzUmF3SWc2SVpUdVVGL2J1N0Qxb3ZjTkZoMnNaQ2ZRODJVN3kvVytCdFYyZnNyelBIbzdUOE85cTVMcHliK2JZU0tLRVptanA5VzN4K1hIdE9sd3VuYlhiYWpNQlhldkxOUXpDb3BZRHJMVDA1Qm5tam1UOE5Xd2d4YXBvZUN2T2I2K2NuQkFyZ2kwTGFXRTlnMFZLT2puTVZsL0FtZUtFY0hLOEc0MThuT0RsWWRRQ2FDUkdIbll3Uzk4WUVOVzBKUzJtZlJvSkV0VjBNUkFQRXJ3UnZTSGFrM1lRaVQxWjl6UGZCdENxSjhKZnJNWFY2ZjhaVnRMZjdiSy9tKzFJRjNKMUdxRHQxTjZrd1l6dmNyWkZ2TEwzdHY2QnREVHZXY3FSMmtCaUpsRHFXM1gxK0wzWkxNa2dyVm00K1lRTXdSeUJiYm0zdWZkemFHZUYyMjBSODFialBZR2hoZ2YvTEh1M1VnUTdGeUhhZjJKaWtEcjJnb3hPVG1MdkJNL3NqKytkaW9sS3c9PQo=";
    sshKey = cfg.sshKey;
  };

  monaco = {
    systems = [ "aarch64-linux" ];
    sshUser = "builder";
    # Use legacy serve so the guest's `cores` setting is authoritative.
    protocol = "ssh";
    # One connection per client. The guest uses four cores per build, so a
    # single client uses half of the 8-vCPU builder and the daemon cgroup
    # bounds a rare multi-client burst.
    maxJobs = 1;
    speedFactor = 2;
    supportedFeatures = [ "benchmark" "big-parallel" ];
    mandatoryFeatures = [ ];
    hostName = "monaco-linux-builder";
    # Nix expects base64 of the complete OpenSSH public-key file.
    publicHostKey = "c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSUpCV2N4Yi9CbGFxdDFhdU90RStGOFFVV3JVb3RpQzVxQkorVXVFV2RWQ2Igcm9vdEBuaXhvcwo=";
    sshKey = cfg.sshKey;
  };
in
{
  imports = [ ./secrets.nix ];

  options.features.remote-builder = {
    sshKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Manually provisioned SSH private key used for the remote builders.";
    };

    aarch64Builder = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      description = ''
        Whether to use the Mac Mini's shared aarch64-linux builder. Enabled by
        default on Linux clients; Monaco already has the local builder entry.
      '';
    };
  };

  config = {
    nix.distributedBuilds = cfg.sshKey != null;
    nix.settings.builders-use-substitutes = true;
    environment.etc."ssh/ssh_config.d/90-nix-remote-builder.conf".text = ''
      Host naphthalene.impetuo.us
        IdentitiesOnly yes
        IdentityAgent none
    '' + lib.optionalString (cfg.sshKey != null && cfg.aarch64Builder) ''
      Host monaco-linux-builder
        HostName monaco.impetuo.us
        Port 31022
        User builder
        HostKeyAlias monaco-linux-builder
        IdentitiesOnly yes
        IdentityAgent none
    '';
    nix.buildMachines =
      lib.optionals (cfg.sshKey != null) [ naphthalene ]
      ++ lib.optionals (cfg.sshKey != null && cfg.aarch64Builder) [ monaco ];
  };
}
