{
  description = "CI stub for the private nixfonts flake input";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      mkStub = system:
        derivation {
          name = "nixfonts-stub";
          inherit system;
          builder = "/bin/sh";
          args = [
            "-c"
            "mkdir -p $out/share/fonts && echo stub > $out/share/fonts/stub"
          ];
        };
    in
    {
      packages = builtins.listToAttrs (map
        (system: {
          name = system;
          value = {
            mbtype = mkStub system;
            all = mkStub system;
          };
        })
        systems);

      legacyPackages = builtins.listToAttrs (map
        (system: {
          name = system;
          value = {
            mbtype.all = mkStub system;
            all = mkStub system;
          };
        })
        systems);
    };
}
