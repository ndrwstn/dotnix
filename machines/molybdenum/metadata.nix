{
  system = "x86_64-linux";
  role = "laptop";
  cacheProfile = "workstation";
  features = [ "cachix-push" "opencode-browse" ];
  users = [ "austin" ];
  windowManagers = [ "i3" ];
}
