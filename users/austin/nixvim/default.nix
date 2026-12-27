# users/austin/nixvim/default.nix
{ config
, pkgs
, lib
, texlivePackage
, unstable
, ...
}:
let
  # Focus the existing Rex `tdf` pane for the compiled PDF, or create one
  # beside the current block. tdf hot-reloads the same file, so this is
  # normally just a focus switch. Outside Rex, fall back to `open`.
  tdfRex = pkgs.writeShellScriptBin "tdf-rex" ''
    set -eu
    pdf=''${1:?usage: tdf-rex FILE.pdf}

    if [ -z "''${REX_SESSION:-}" ] || ! command -v rex >/dev/null 2>&1; then
      exec open "$pdf"
    fi

    if rex --autostart=false block focus tdf >/dev/null 2>&1; then
      exit 0
    fi

    if rex --autostart=false split --label tdf --focus=false -- tdf "$pdf"; then
      exit 0
    fi

    exec open "$pdf"
  '';
in
lib.mkMerge [
  {
    enable = true;
    globals = {
      mapleader = " ";
      maplocalleader = " ";
    };
    extraPackages = [
      texlivePackage
      pkgs.texlab
      # NOTE: pkgs.skim is the skim fuzzy finder, not the macOS Skim PDF
      # app (Homebrew provides that). Kept for now; candidate for removal
      # on a future maintenance pass.
      (if pkgs.stdenv.isDarwin then pkgs.skim else pkgs.zathura)
      # Add build tools for compilation (fixes gcc errors)
      pkgs.stdenv.cc # Complete C/C++ toolchain with headers
      pkgs.pkg-config # Library discovery tool often needed by build systems
      pkgs.gnumake # Make build tool (commonly required)
    ] ++ lib.optionals pkgs.stdenv.isDarwin [ tdfRex ];
  }
  (import ./keymaps.nix)
  (import ./plugins.nix { inherit pkgs texlivePackage lib; })
  (import ./options.nix)
  (import ./extra.nix { inherit pkgs unstable config; })
  (import ./diagnostics.nix)
]
