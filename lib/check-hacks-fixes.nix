{ lib }:

let
  mkHack =
    { name
    , reviewAfter
    , description
    , ...
    }:
    {
      inherit name reviewAfter description;
      warning = "Temporary workaround (${name}): ${description} Recheck upstream after ${reviewAfter}.";
    };

  msitools = import ../overlays/msitools.nix { inherit mkHack; };
  meowpdfHack = import ../overlays/meowpdf.nix { inherit mkHack; };

  # Overlays that are safe to apply on every platform.  The meowpdf overlay
  # only widens meta.platforms, so it is a no-op on Linux.
  commonOverlays = [ meowpdfHack.overlay ];

  naphthalene = mkHack {
    name = "naphthalene-build-parallelism";
    reviewAfter = "2027-03-01";
    description = "Naphthalene's build concurrency and memory ceiling are pinned to its 12 GiB container (cores = 3, client maxJobs = 2, user.slice MemoryHigh/MemoryMax).";
  };

  all = [ msitools.hack meowpdfHack.hack naphthalene ];

  warningsFor = hacks: map (hack: hack.warning) hacks;

  datePattern = "[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])";

  isValidDate = value:
    builtins.isString value && builtins.match datePattern value != null;

  validateHack = hack:
    let
      name = hack.name or null;
      description = hack.description or null;
      reviewAfter = hack.reviewAfter or null;
    in
    if !(builtins.isString name) || name == "" then
      throw "Workaround entry is missing a non-empty name"
    else if !(builtins.isString description) || description == "" then
      throw "Workaround '${name}' is missing a non-empty description"
    else if !isValidDate reviewAfter then
      throw "Workaround '${name}' has a malformed reviewAfter date '${builtins.toJSON reviewAfter}' (expected YYYY-MM-DD)"
    else hack;

  validateHacks = hacks:
    let
      checked = map validateHack hacks;
      names = map (hack: hack.name) checked;
      duplicates = lib.unique (builtins.filter
        (name: builtins.length (builtins.filter (n: n == name) names) > 1)
        names);
    in
    if duplicates != [ ] then
      throw "Workaround names must be unique: ${lib.concatStringsSep ", " duplicates}"
    else checked;
in
{
  inherit all naphthalene;

  nixos = {
    overlays = commonOverlays ++ [ msitools.overlay ];
    warnings = warningsFor [ msitools.hack ];
  };

  darwin = {
    overlays = commonOverlays;
    warnings = warningsFor [ meowpdfHack.hack ];
  };

  check =
    { today
    , hacks ? all
    }:
    let
      checkedToday =
        if !isValidDate today then
          throw "Invalid workaround check date '${builtins.toJSON today}' (expected YYYY-MM-DD)"
        else
          today;
      checkedHacks = validateHacks hacks;
      expired = builtins.filter
        (hack: builtins.compareVersions checkedToday hack.reviewAfter > 0)
        checkedHacks;
    in
    if expired == [ ]
    then true
    else throw "Nix workaround review dates have passed: ${lib.concatStringsSep ", " (map (hack: "${hack.name} (${hack.reviewAfter})") expired)}";
}
