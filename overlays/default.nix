{ hackFixes }:

[
  (import ./ghostty.nix)
]
++ hackFixes.nixos.overlays
