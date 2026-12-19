{
  system = "x86_64-linux";
  role = "laptop";
  cacheProfile = "workstation";
  features = [ "remote-builder" "cachix-push" ];
  users = [ "austin" "jessica" ];
  windowManagers = [ "gnome" "hyprland" ];
}
