{
  system = "x86_64-linux";
  role = "laptop";
  cacheProfile = "workstation";
  features = [ "cachix-push" ];
  users = [ "austin" ];
  windowManagers = [ "i3" ];
}
