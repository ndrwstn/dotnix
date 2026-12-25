# users/austin/librewolf.nix
#
# LibreWolf profile shared by all systems. The package is configured by
# common/librewolf.nix (VaultConnect, Redirector, RECAP and the unsigned-extension prefs);
# Home Manager manages the profile plus VaultConnect and Redirector managed settings.
{ lib, ... }:
{
  programs.librewolf = {
    enable = true;
    package = null;
    profiles.default = {
      # The package policy installs VaultConnect and Redirector; the Home Manager
      # profile extensions directory would be replaced by the browser's default
      # uBlock policy.
      extensions.packages = lib.mkForce [ ];
      settings = {
        "xpinstall.signatures.required" = false;
        "extensions.autoDisableScopes" = 0;

        # LibreWolf asks where to save every download by default. Save normal
        # downloads to Downloads and enable Alt/Option-click to save a link
        # directly; right-click "Save Link As..." still prompts for a folder.
        "browser.download.useDownloadDir" = true;
        "browser.download.folderList" = 1;
        "browser.altClickSave" = true;
      };

      # Local SearXNG instance; only reachable on the LAN or VPN.
      # force is required because LibreWolf may replace the generated
      # search.json.mozlz4 symlink.
      search = {
        force = true;
        default = "searxng";
        privateDefault = "searxng";
        order = [ "searxng" "ddg" "wikipedia" ];
        engines.searxng = {
          name = "SearXNG";
          urls = [{
            template = "https://search.impetuo.us/search?q={searchTerms}";
          }];
          icon = "https://search.impetuo.us/static/themes/simple/img/favicon.png";
          definedAliases = [ "@s" ];
        };
      };
    };
  };

  vaultconnect = {
    install = true;
    managed = {
      server = "https://vault.impetuo.us";
      email = "austin@impetuo.us";
    };
  };

  # Installed by the package policy in common/librewolf.nix; Home Manager only
  # writes the read-only managed rules.
  redirector = {
    browsers = [ "librewolf" ];
    managed.redirects = [
      {
        description = "Wikipedia → Grokipedia";
        includePattern = "^https?://(?:[a-z0-9-]+\\.)?(?:m\\.)?wikipedia\\.org/wiki/([^?#]+)(?:[?#].*)?$";
        redirectUrl = "https://grokipedia.com/page/$1";
        patternType = "R";
      }
      {
        description = "Fandom → BreezeWiki";
        includePattern = "https://*.fandom.com/wiki/*";
        excludePattern = "https://www.fandom.com/*";
        redirectUrl = "https://breezewiki.com/$1/wiki/$2";
        patternType = "W";
      }
    ];
  };
}
