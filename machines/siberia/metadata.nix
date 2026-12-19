{
  system = "x86_64-linux";
  role = "desktop";
  cacheProfile = "workstation";
  features = [ "remote-builder" "cachix-push" "airplay" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ "hyprland" "i3" ];
}
