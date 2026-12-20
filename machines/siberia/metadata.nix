{
  system = "x86_64-linux";
  role = "desktop";
  cacheProfile = "workstation";
  features = [ "remote-builder" "cachix-push" "airplay" "opencode-browse" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ "hyprland" "i3" ];
}
