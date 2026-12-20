{
  system = "aarch64-darwin";
  role = "desktop";
  cacheProfile = "workstation";
  features = [ "llm" "clamav" "remote-builder" "opencode-browse" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ ];
}
