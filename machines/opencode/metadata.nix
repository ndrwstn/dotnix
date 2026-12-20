{
  system = "x86_64-linux";
  role = "virtual";
  cacheProfile = "sandbox";
  features = [ "impermanence" "opencode-browse" ];
  users = [ "austin" ];
  windowManagers = [ ];
}
