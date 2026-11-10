# REA (rea-agents) prerequisites and analysis tooling.
#
# Membership in a machine's metadata (features = [ ... "rea" ]) is the toggle.
# This provisions everything REA can use except vendor tools that cannot be
# packaged (Hopper, IDA) and REA's own MCP registration, which the OpenCode
# harness owns.
#
# Java: the profile keeps JAVA_HOME at jdk21. REA's process must see a JDK 25
# because Ghidra 12.2 declares application.java.min=25; that value is supplied
# through the MCP registration environment via the stable
# ~/.local/share/rea/jdk symlink. jdk25 is deliberately not in home.packages so
# it cannot shadow jdk21's java/javac in the profile.
{ pkgs, unstable, ... }:
let
  # Audited upstream release pinned by REA (src/android/JadxRelease.ts).
  # REA never downloads or installs this JAR itself.
  jadxHeadlessMcp = pkgs.fetchurl {
    url = "https://github.com/1013503897/jadx-headless-mcp/releases/download/v0.7.1/jadx-headless-mcp-0.7.1-all.jar";
    sha256 = "6e5eacf500b64292bfb73c49797c1958f6ee44646e43e868039ae7feb573ff75";
  };
in
{
  home-manager.sharedModules = [
    ({ config, lib, ... }:
      let
        home = config.home.homeDirectory;
        reaShare = "${home}/.local/share/rea";
      in
      {
        home.packages = [
          pkgs.nodejs_24 # 24.22.1 on the current stable pin
          pkgs.android-tools
          pkgs.apktool
          unstable.ghidra # 12.2; stable only has 12.0.4, below REA's floor
        ];

        home.sessionPath = [ "${home}/.npm-global/bin" ];

        home.sessionVariables = {
          NPM_CONFIG_PREFIX = "${home}/.npm-global";
          GHIDRA_INSTALL_DIR = "${reaShare}/ghidra";
          REA_ADB_PATH = "${reaShare}/adb";
          REA_APKTOOL_COMMAND = "${reaShare}/apktool";
          REA_JADX_MCP_JAR = "${reaShare}/jadx-headless-mcp-0.7.1-all.jar";
        };

        # Stable paths for the MCP registration environment. Store paths move
        # on every input bump; these symlinks do not.
        home.file = {
          ".local/share/rea/jdk".source = "${pkgs.jdk25.home}";
          ".local/share/rea/ghidra".source = "${unstable.ghidra}/lib/ghidra";
          ".local/share/rea/jadx-headless-mcp-0.7.1-all.jar".source = jadxHeadlessMcp;
          ".local/share/rea/adb".source = "${pkgs.android-tools}/bin/adb";
          ".local/share/rea/apktool".source = "${pkgs.apktool}/bin/apktool";
        };

        # Persistent npm-global install: REA must never be fetched by npx on
        # each spawn. Failure is a warning so an offline switch still applies
        # the rest of the configuration.
        home.activation.reaAgents = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          if [ ! -e "${home}/.npm-global/lib/node_modules/rea-agents/scripts/rea.mjs" ]; then
            $DRY_RUN_CMD ${pkgs.nodejs_24}/bin/npm install --global \
              --prefix "${home}/.npm-global" rea-agents@6.8.0 \
              || echo "warning: rea-agents install failed; run 'npm install --global rea-agents@6.8.0' manually" >&2
          fi
        '';
      })
  ];
}
