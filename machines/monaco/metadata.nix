{
  system = "aarch64-darwin";
  role = "desktop";
  features = [ "llm" "clamav" "remote-builder" "rea" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ ];
}
