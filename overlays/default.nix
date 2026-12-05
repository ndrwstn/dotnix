{ hackFixes }:

[
  (import ./ghostty.nix)
  (import ./vim-plugins.nix)
]
++ hackFixes.nixos.overlays
