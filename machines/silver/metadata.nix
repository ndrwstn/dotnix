{
  system = "x86_64-linux";
  role = "laptop";
  cacheProfile = "workstation";
  features = [ "remote-builder" "cachix-push" "opencode-browse" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ "gnome" "hyprland" ];
}
