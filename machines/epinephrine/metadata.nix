{
  system = "x86_64-linux";
  role = "virtual";
  cacheProfile = "sandbox";
  features = [ "opencode" "impermanence" "sandbox-projects" ];
  users = [ "austin" ];
  windowManagers = [ ];
  access = {
    ssh = true;
    rex = true;
  };
}
