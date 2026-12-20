# OpenCode Browse CLI and browser extension.
#
# Browse is distributed as platform-specific binaries in npm packages and the
# browser extension as a Chrome Web Store CRX. Pin both to the same version so
# the relay and extension protocol stay in sync. Updates are deliberate: the
# host feature disables browse's built-in self-update.
final: prev:

let
  version = "0.5.1";

  extension = prev.fetchurl {
    name = "opencode-browse-extension-${version}.crx";
    url = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=157.0&acceptformat=crx3&x=id%3Dmfnicocicmmlkpjnaffgihfjhdgjkdjg%26installsource%3Dondemand%26uc";
    hash = "sha256-vakjqfFT19cueWGPA8cyxUyNJZmONY48NPPsVDoHdVA=";
  };

  sources = {
    x86_64-linux = {
      # The baseline build avoids requiring AVX2 on Proxmox guest CPUs.
      package = "browse-linux-x64-baseline";
      hash = "sha512-6nZG+e73nOqhwJwuEjcbij7L1fiQAKfEiWIDX9oeLlfY9EkSHyoqg5ARQKjP4YFze4h8v5yx8jK42jbao5ykIA==";
    };
    aarch64-linux = {
      package = "browse-linux-arm64";
      hash = "sha512-rCeF6gCeCMpx8u4CqOwc+mkmmhfKPcKZFTfGsRapAjClVius+hOpwbiiX3X8u5kls4Yfq/hiTnpYHzS6nKbY7A==";
    };
    aarch64-darwin = {
      package = "browse-darwin-arm64";
      hash = "sha512-S29NnDVGmbEZA7VPoFA/jaTVdk2XQS9S9baoTqBNIQI9oCrAcKfPtwOlGzHOuBGe1JEQcCCMBEztnpWsfbzxRA==";
    };
    x86_64-darwin = {
      package = "browse-darwin-x64";
      hash = "sha512-KZ9zbhBzE7cUERQ5HkXsDdqm/MsaRWv0XvNmC2o/udVXShxifhc5iApO5CChwJ+/K0UjKqOIeU1q4HmWqcDf0w==";
    };
  };

  source = system:
    sources.${system} or (throw "opencode-browse: unsupported system '${system}'");

  mkBrowse = system:
    let
      info = source system;
    in
    prev.stdenv.mkDerivation {
      pname = "opencode-browse";
      inherit version;

      src = prev.fetchurl {
        url = "https://registry.npmjs.org/@opencode/${info.package}/-/${info.package}-${version}.tgz";
        hash = info.hash;
      };

      nativeBuildInputs = prev.lib.optional prev.stdenv.isLinux prev.autoPatchelfHook;
      buildInputs = prev.lib.optional prev.stdenv.isLinux prev.stdenv.cc.cc.lib;

      # The binary is already stripped upstream and Darwin signatures must be
      # preserved.
      dontStrip = true;
      dontConfigure = true;
      dontBuild = true;

      unpackPhase = ''
        runHook preUnpack
        tar -xzf "$src"
        runHook postUnpack
      '';

      installPhase = ''
        runHook preInstall
        install -Dm755 package/bin/browse "$out/bin/browse"
        runHook postInstall
      '';

      meta = with prev.lib; {
        description = "OpenCode Browse MCP relay CLI";
        homepage = "https://github.com/anomalyco/browse";
        license = licenses.mit;
        mainProgram = "browse";
        platforms = [
          "x86_64-linux"
          "aarch64-linux"
          "x86_64-darwin"
          "aarch64-darwin"
        ];
      };
    };
in
{
  opencode-browse = mkBrowse prev.stdenv.hostPlatform.system;
  opencode-browse-extension = extension;
}
