{ mkHack }:

let
  hack = mkHack {
    name = "meowpdf-darwin-platforms";
    reviewAfter = "2027-03-01";
    description = "nixpkgs marks meowpdf as Linux-only even though it builds and runs on Darwin; widen meta.platforms until upstream does.";
  };
in
{
  inherit hack;

  overlay = final: prev:
    if prev ? meowpdf then {
      meowpdf = prev.meowpdf.overrideAttrs (old: {
        meta = old.meta // {
          platforms = old.meta.platforms ++ prev.lib.platforms.darwin;
        };
      });
    } else { };
}
