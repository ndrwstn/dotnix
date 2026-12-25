# lib/librewolf-extensions.nix
#
# LibreWolf extension policy shared by every system. The package overlay in
# common/librewolf.nix turns this into extraPolicies for pkgs.librewolf.
#
# Add-ons are installed through LibreWolf's policy rather than Home Manager's
# profile extensions directory: LibreWolf's default uBlock policy owns that
# directory and replaces the Home Manager symlink.
#
# Pinned AMO XPIs are copied into the Nix store unchanged, so their Mozilla
# signatures remain valid. Fork XPIs come from their own flakes and use the
# fork's extension ID. updates_disabled keeps Firefox from drifting to a
# newer AMO version behind Nix's back.
{ pkgs
, vaultconnect
, redirector
}:
let
  vaultconnectXpi = vaultconnect.packages.${pkgs.stdenv.hostPlatform.system}.vaultconnect-xpi;
  redirectorXpi = redirector.packages.${pkgs.stdenv.hostPlatform.system}.redirector-xpi;

  pinned = { name, url, hash }: pkgs.fetchurl { inherit name url hash; };

  local = { xpi, file ? null }: {
    installation_mode = "normal_installed";
    install_url =
      if file == null
      then "file://${xpi}"
      else "file://${xpi}/${file}";
    updates_disabled = true;
  };

  recap = pinned {
    name = "recap-2.8.9.xpi";
    url = "https://addons.mozilla.org/firefox/downloads/file/4938599/recap_195534-2.8.9.xpi";
    hash = "sha256-EjhK19n3ZUgWPFaYKGbx1TdecSENcPbWDY7nr4i+sk0=";
  };
in
{
  ExtensionSettings = {
    "${vaultconnectXpi.extid}" = local {
      xpi = vaultconnectXpi;
      file = "vaultconnect.xpi";
    };
    "${redirectorXpi.extid}" = local {
      xpi = redirectorXpi;
      file = "redirector.xpi";
    };
    "info@recapthelaw.org" = local { xpi = recap; };
  };
}
