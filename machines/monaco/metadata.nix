{
  system = "aarch64-darwin";
  role = "desktop";
  cacheProfile = "workstation";
  features = [ "llm" "clamav" "remote-builder" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ ];
}
