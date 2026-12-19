{
  system = "x86_64-linux";
  role = "virtual";
  cacheProfile = "builder";
  features = [ "cachix-push" ];
  users = [ "austin" ];
  windowManagers = [ ];
}
