# OpenCode Browse CLI and browser extension.
#
# Browse is distributed as platform-specific binaries in npm packages and the
# browser extension as a Chrome Web Store CRX. Pin both to the same version so
# the relay and extension protocol stay in sync. Updates are deliberate: the
# host feature disables browse's built-in self-update.
final: prev:

let
  version = "0.5.3";

  extension = prev.fetchurl {
    name = "opencode-browse-extension-${version}.crx";
    inherit version;
    url = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=157.0&acceptformat=crx3&x=id%3Dmfnicocicmmlkpjnaffgihfjhdgjkdjg%26installsource%3Dondemand%26uc";
    hash = "sha256-qiYR4OLqP8sgTEKtiebVebgZw2KN2+n16F4e3qMQMFw=";
  };

  sources = {
    x86_64-linux = {
      # The baseline build avoids requiring AVX2 on Proxmox guest CPUs.
      package = "browse-linux-x64-baseline";
      hash = "sha512-TxqdFa3Si3gvjVF/ToSqzDxw3zutZ38G4jB9tijHUKjmxKdQA69NOjDTCiw5zFogsUyc83pihHfUIZSgPlk6XA==";
    };
    aarch64-linux = {
      package = "browse-linux-arm64";
      hash = "sha512-9IUZ6tNd+Kv6cxI1Ks2vZ5vcBaLfaboRxHP7UQdmz1uqplCtBlDOPj6j6ZWF3LJLNQ1cwYfVu7PKPrci/NT4VQ==";
    };
    aarch64-darwin = {
      package = "browse-darwin-arm64";
      hash = "sha512-/73ih7tO5ph1vqXgHzgVwMybaTo9TFRPeVex20dYbUGd/Rks56QdZsQ5gTEl6SgtA/uHEKE0tgPYC8KlMh4f4g==";
    };
    x86_64-darwin = {
      package = "browse-darwin-x64";
      hash = "sha512-SKRU3POS2CwphYH0l7GOSrtiR/V8jf8Pqf457vPbxs2WbWdG0J4f18ubB5oMBOqleLTM/8UkapQce0iY+xbtDw==";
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
