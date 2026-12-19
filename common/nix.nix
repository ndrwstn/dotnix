{ config, lib, ... }:
let
  caches = {
    official = {
      substituter = "https://cache.nixos.org";
      key = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
    };
    nixCommunity = {
      substituter = "https://nix-community.cachix.org";
      key = "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=";
    };
    nixautopkgs = {
      substituter = "https://nixautopkgs.cachix.org";
      key = "nixautopkgs.cachix.org-1:dVN391kfq3oI6zACdX380CNiFyHWjXOLQwDNYQWwnbk=";
    };
    dotnix = {
      substituter = "https://ndrwstn-dotnix.cachix.org";
      key = "ndrwstn-dotnix.cachix.org-1:FDHQDhPr2ArkrwdCHouf72rOL4ywQsVa0T4i2eG9tGg=";
    };
    vicinae = {
      substituter = "https://vicinae.cachix.org";
      key = "vicinae.cachix.org-1:1kDrfienkGHPYbkpNj1mWTr7Fm1+zcenzgTizIcI3oc=";
    };
    nixvim = {
      substituter = "https://nixvim.cachix.org";
      key = "nixvim.cachix.org-1:8xrm/43sWNaE3sqFYil49+3wO5LqCbS4FHGhMCuPNNA=";
    };
  };

  allCaches = [
    caches.official
    caches.nixCommunity
    caches.nixautopkgs
    caches.dotnix
    caches.vicinae
    caches.nixvim
  ];

  profiles = {
    workstation = allCaches;
    builder = allCaches;
    sandbox = [
      caches.official
      caches.nixautopkgs
      caches.dotnix
    ];
  };

  selectedCaches = profiles.${config._astn.machine.cacheProfile};
in
{
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    substituters = map (cache: cache.substituter) selectedCaches;
    trusted-public-keys = map (cache: cache.key) selectedCaches;
  };
}
