# Route sandbox OpenCode Browse MCP to Monaco's local relay over SSH.
# The sandbox host key is authorized on Monaco only for the forced
# `browse mcp` command; other Browse subcommands remain local.
{ ... }:

let
  browseKeys = import ../../lib/opencode-browse-keys.nix;
in
{
  features.opencode-browse = {
    mcpHost = "monaco.impetuo.us";
    mcpUseSudo = true;
    mcpHostPublicKey = browseKeys.monacoHost;
  };
}
