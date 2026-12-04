{ mkHack }:

{
  hack = mkHack {
    name = "msitools-checks";
    reviewAfter = "2027-03-01";
    description = "msitools 0.106 tests fail with libgsf >= 1.14.59 on the pinned nixpkgs; apply the upstream fix until the stable backport lands (nixpkgs#592679).";
  };

  overlay = final: prev: {
    # Consumers such as LTspice only need the built tools, but keep the
    # upstream test fix so msitools itself remains tested.
    msitools = prev.msitools.overrideAttrs (old: {
      doCheck = true;
      patches = (old.patches or [ ]) ++ [
        (prev.fetchpatch2 {
          name = "libmsi-open-0-byte-streams-with-libgsf-1.14.59.patch";
          url = "https://gitlab.gnome.org/GNOME/msitools/-/commit/fc2daea77a1186a946304c930727223333266a1b.patch?full_index=1";
          hash = "sha256-SomD7V5pb8Ai9io7FLS7W3MnqsRxMsPwLlNVBwmgerY=";
        })
      ];
    });
  };
}
