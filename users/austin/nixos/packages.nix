# users/austin/nixos/packages.nix
{ config
, pkgs
, ...
}: {
  home.packages = with pkgs; [
    # 1Password GUI only; no CLI/agent integration.
    _1password-gui
    # calibre ## fails to build 2025-08-31
    dbeaver-bin
    # plex-desktop
    vscodium-fhs
  ];
}
