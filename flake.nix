# flake.nix
{
  description = "@astn multi-system nix configuration";

  inputs = {
    # Core dependencies
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    # Darwin support
    nix-darwin = {
      url = "github:LnL7/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Darwin login items management
    darwin-login-items.url = "github:uncenter/nix-darwin-login-items";

    # Home Manager
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Neovim configuration
    nixvim.url = "github:nix-community/nixvim/nixos-26.05";

    # Hunk review-first terminal diff viewer
    hunk = {
      url = "github:modem-dev/hunk";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets management
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Impermanence for explicitly provisioned disposable VMs.
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixautopkgs flake
    nixautopkgs.url = "github:ndrwstn/nixautopkgs/master";

    # Private licensed fonts (Gitea deploy key required to fetch)
    nixfonts = {
      url = "git+ssh://git@gitea.impetuo.us/austin/nixfonts.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # REX config object (private Gitea repo). Sandboxes consume this pinned
    # snapshot immutably; personal hosts deploy the working checkout manually
    # with the REX repo's bin/deploy-config.
    rex-config = {
      url = "git+ssh://git@gitea.impetuo.us/austin/rex-config.git?ref=dev";
      flake = false;
    };

    # MCP servers for AI tooling
    mcp-servers-nix = {
      url = "github:natsukium/mcp-servers-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # VaultConnect browser extension (forked Vaultwarden client)
    vaultconnect = {
      url = "github:ndrwstn/vaultconnect?ref=dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Redirector browser extension (fork with Nix packaging and Home Manager module)
    redirector = {
      url = "github:ndrwstn/Redirector?ref=dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # GoVault desktop client + gv CLI (fork with Nix flake)
    govault = {
      url = "github:ndrwstn/govault?ref=dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Vicinae launcher (Raycast-like for Linux)
    # Note: Not using 'follows' to ensure we use upstream's nixpkgs pin,
    # which aligns with their Cachix cache and avoids unnecessary rebuilds
    vicinae.url = "github:vicinaehq/vicinae";

    # Superlogical Rex terminal multiplexer (prebuilt binary flake)
    rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
  };

  outputs =
    inputs @ { self
    , nixpkgs
    , nixpkgs-unstable
    , nix-darwin
    , darwin-login-items
    , home-manager
    , nixvim
    , hunk
    , agenix
    , impermanence
    , nixautopkgs
    , mcp-servers-nix
    , vaultconnect
    , redirector
    , govault
    , rex
    , vicinae

    , ...
    }:
    let
      # Import our auto-discovery library
      autoDiscovery = import ./lib/auto-discovery.nix { inherit (nixpkgs) lib; };
      hackFixes = import ./lib/check-hacks-fixes.nix {
        inherit (nixpkgs) lib;
      };

      hackFixesSelfTest =
        let
          sample = {
            name = "test-workaround";
            reviewAfter = "2027-03-01";
            description = "Synthetic boundary-test workaround";
          };
          passes = today: hacks:
            (builtins.tryEval (hackFixes.check { inherit today hacks; })).success;
          cases = [
            { name = "day-before"; actual = passes "2027-02-28" [ sample ]; expected = true; }
            { name = "review-date"; actual = passes "2027-03-01" [ sample ]; expected = true; }
            { name = "day-after"; actual = passes "2027-03-02" [ sample ]; expected = false; }
            {
              name = "malformed-review-date";
              actual = passes "2027-03-01" [ (sample // { reviewAfter = "2027-3-1"; }) ];
              expected = false;
            }
            { name = "malformed-today"; actual = passes "not-a-date" [ sample ]; expected = false; }
            {
              name = "missing-description";
              actual = passes "2027-03-01" [ (sample // { description = ""; }) ];
              expected = false;
            }
            { name = "duplicate-name"; actual = passes "2027-03-01" [ sample sample ]; expected = false; }
            { name = "current-registry-valid"; actual = passes "1970-01-01" hackFixes.all; expected = true; }
          ];
          failures = builtins.filter (case: case.actual != case.expected) cases;
        in
        if failures == [ ]
        then true
        else throw "Workaround check self-test failed: ${builtins.concatStringsSep ", " (map (case: case.name) failures)}";

      # System types to support
      supportedSystems = [ "x86_64-linux" "aarch64-darwin" "x86_64-darwin" ];

      # Common configuration for all systems
      sharedModules = [
        ({ config
         , pkgs
         , lib
         , ...
         }:
          let
            nixosOverlays = import ./overlays { inherit hackFixes; };
            unstable = import nixpkgs-unstable {
              system = pkgs.stdenv.hostPlatform.system;
              config.allowUnfree = true;
              overlays = lib.optionals pkgs.stdenv.isLinux nixosOverlays;
            };
            autopkgs = nixautopkgs.packages.${pkgs.stdenv.hostPlatform.system};
            mcppkgs = mcp-servers-nix.packages.${pkgs.stdenv.hostPlatform.system};
          in
          {
            home-manager.extraSpecialArgs = { inherit unstable autopkgs hunk mcppkgs; };
            home-manager.sharedModules = [ vaultconnect.homeModules.default ];
          })
      ];

      # Discover valid machine directories using our abstraction
      validMachines =
        let
          dirs = autoDiscovery.discoverDirectories {
            basePath = ./machines;
            excludeNames = [ "common" ];
            filterPredicate = dir: builtins.pathExists (dir + "/configuration.nix");
          };
          normalized = map nixpkgs.lib.toLower dirs;
          duplicates = nixpkgs.lib.unique (builtins.filter
            (lower: builtins.length (builtins.filter (n: n == lower) normalized) > 1)
            normalized);
        in
        if duplicates != [ ]
        then throw "Machine directories collide after normalization: ${nixpkgs.lib.concatStringsSep ", " duplicates}"
        else dirs;

      # Machine composition is declared next to each machine, rather than
      # inferred from configuration comments or system-name regexes.
      machineMetadata = name:
        let
          metadataPath = ./machines + "/${name}/metadata.nix";
        in
        if !builtins.pathExists metadataPath then
          throw "Machine '${name}': missing metadata.nix"
        else
          import metadataPath;

      featureModuleFor = feature:
        let
          featurePath = ./features + "/${feature}";
          filePath = ./features + "/${feature}.nix";
          directoryPath = featurePath + "/default.nix";
        in
        if builtins.pathExists filePath
        then filePath
        else if builtins.pathExists directoryPath
        then directoryPath
        else null;

      hasDuplicates = values:
        builtins.length values != builtins.length (nixpkgs.lib.unique values);

      validateMachine = name:
        let
          dir = ./machines + "/${name}";
          metadata = machineMetadata name;
          system = metadata.system or null;
          role = metadata.role or null;
          features = metadata.features or null;
          users = metadata.users or null;
          featurePath = feature: featureModuleFor feature;
          userProfilePath = user:
            let userDir = ./users + "/${user}"; in
            if builtins.pathExists (userDir + "/${role}.nix")
            then userDir + "/${role}.nix"
            else userDir + "/default.nix";
          unknownFeatures =
            if builtins.isList features && builtins.all builtins.isString features
            then builtins.filter (feature: featurePath feature == null) features
            else [ ];
          # remote-builder intentionally has no platform restriction: selecting
          # it in machine metadata is the explicit approval for that machine to
          # act as a builder client (Darwin or NixOS).
          featureRequirements = {
            airplay = "Linux/NixOS";
            cachix-push = "Linux/NixOS";
            impermanence = "Linux/NixOS";
            opencode = "Linux/NixOS";
            sandbox-projects = "Linux/NixOS";
          };
          incompatibleFeatures =
            if builtins.isList features && builtins.all builtins.isString features
            then
              builtins.filter
                (feature:
                  let requirement = featureRequirements.${feature} or null; in
                  requirement != null && !(nixpkgs.lib.hasSuffix "-linux" system))
                features
            else [ ];
          unknownUsers =
            if builtins.isList users && builtins.all builtins.isString users && builtins.isString role
            then
              builtins.filter
                (user:
                  !builtins.pathExists (./users + "/${user}/system.nix")
                  || !builtins.pathExists (userProfilePath user))
                users
            else [ ];
          missingHardware =
            system == "x86_64-linux"
            && builtins.isString role
            && role != "virtual"
            && !builtins.pathExists (dir + "/hardware-configuration.nix");
        in
        if !builtins.isAttrs metadata then
          throw "Machine '${name}': metadata.nix must return an attribute set"
        else if !builtins.pathExists (dir + "/configuration.nix") then
          throw "Machine '${name}': missing configuration.nix"
        else if !builtins.isString system then
          throw "Machine '${name}': metadata.nix must define a string 'system'"
        else if !builtins.elem system supportedSystems then
          throw "Machine '${name}': unsupported system '${system}' (expected one of ${nixpkgs.lib.concatStringsSep ", " supportedSystems})"
        else if !builtins.isString role then
          throw "Machine '${name}': metadata.nix must define a string 'role'"
        else if !builtins.pathExists (./roles + "/${role}/default.nix") then
          throw "Machine '${name}': unknown role '${role}'"
        else if !builtins.isList features || !builtins.all builtins.isString features then
          throw "Machine '${name}': metadata.nix must define a list of string 'features'"
        else if hasDuplicates features then
          throw "Machine '${name}': duplicate entries in metadata.features"
        else if unknownFeatures != [ ] then
          throw "Machine '${name}': unknown feature(s): ${nixpkgs.lib.concatStringsSep ", " unknownFeatures}"
        else if incompatibleFeatures != [ ] then
          let feature = builtins.head incompatibleFeatures; in
          throw "Machine '${name}': feature '${feature}' requires ${featureRequirements.${feature}} (selected system is '${system}')"
        else if !builtins.isList users || !builtins.all builtins.isString users then
          throw "Machine '${name}': metadata.nix must define a list of string 'users'"
        else if hasDuplicates users then
          throw "Machine '${name}': duplicate entries in metadata.users"
        else if unknownUsers != [ ] then
          throw "Machine '${name}': missing user profile or system module for user(s): ${nixpkgs.lib.concatStringsSep ", " unknownUsers}"
        else if missingHardware then
          throw "Machine '${name}': Linux machine with role '${role}' requires hardware-configuration.nix"
        else
          metadata;

      # Client-side connection inventory derived from machine metadata.
      sandboxHosts =
        let
          entries = map
            (name:
              let
                access = (machineMetadata name).access or { };
              in
              {
                inherit name;
                access = {
                  ssh = access.ssh or false;
                  rex = access.rex or false;
                };
              })
            validMachines;
        in
        builtins.filter (host: host.access.ssh || host.access.rex) entries;

      # Common system configuration based on OS type
      systemConfig = type:
        {
          nixos = {
            builder = nixpkgs.lib.nixosSystem;
            hmModule = home-manager.nixosModules.home-manager;
            systemModule = ./systems/nixos;
          };
          darwin = {
            builder = nix-darwin.lib.darwinSystem;
            hmModule = home-manager.darwinModules.home-manager;
            systemModule = ./systems/darwin;
          };
        }.${type};

      # Function to create machine configuration
      buildMachine = name:
        let
          metadata = validateMachine name;
          systemType = metadata.system;

          # Detect OS type from system string
          osType = if nixpkgs.lib.hasSuffix "-linux" systemType then "nixos" else "darwin";

          # Rex publishes Linux binaries and an Apple-silicon macOS binary.
          rexSupported = builtins.elem systemType [
            "x86_64-linux"
            "aarch64-linux"
            "aarch64-darwin"
          ];

          # Get appropriate system configuration
          sysConfig = systemConfig osType;

          # Hardware configuration path - with fallback
          hardwareConfig =
            let
              path = ./machines + "/${name}/hardware-configuration.nix";
              pathExists = builtins.pathExists path;
            in
            if pathExists
            then path
            else null;

          # User configuration is selected from machine metadata.  A user may
          # provide a role-specific profile (for example, Austin's minimal
          # virtual profile); otherwise their default profile is used.
          usersDir = ./users;

          unstable = import nixpkgs-unstable {
            system = systemType;
            config.allowUnfree = true;
            overlays = nixpkgs.lib.optionals (osType == "nixos") (import ./overlays { inherit hackFixes; });
          };

          autopkgs = nixautopkgs.packages.${systemType};
          mcppkgs = mcp-servers-nix.packages.${systemType};

          # Keep the system-facing package name stable while nixautopkgs
          # transitions its beta package from opencode2 to opencode.  Once the
          # upstream package is renamed, this falls through to it directly.
          opencode =
            if builtins.hasAttr "opencode2" autopkgs
            then
              nixpkgs.legacyPackages.${systemType}.symlinkJoin
                {
                  name = "opencode";
                  paths = [ autopkgs.opencode2 ];
                  postBuild = ''
                    ln -s opencode2 "$out/bin/opencode"
                  '';
                }
            else autopkgs.opencode;

          # Function to build user imports
          buildUserConfig = user: {
            name = user;
            value =
              let
                roleProfile = usersDir + "/${user}/${metadata.role}.nix";
                userProfile =
                  if builtins.pathExists roleProfile
                  then roleProfile
                  else usersDir + "/${user}";
              in
              {
                imports =
                  [ userProfile ]
                  ++ nixpkgs.lib.optional (user == "austin") redirector.homeModules.default;
              };
          };

          # Create attrset of user configs
          userConfigSet = builtins.listToAttrs (map buildUserConfig metadata.users);

          # System account declarations are selected by machine metadata too.
          userSystemModules = map
            (user: usersDir + "/${user}/system.nix")
            metadata.users;

          # Machine modules - with hardware if it exists
          machineModules =
            [
              (./machines + "/${name}/configuration.nix")
            ]
            ++ (
              if hardwareConfig != null
              then [ hardwareConfig ]
              else [ ]
            );

          roleDir = ./roles + "/${metadata.role}";
          roleModule = roleDir + "/default.nix";
          platformRoleModule = roleDir + "/${osType}.nix";
          roleModules =
            [ roleModule ]
            ++ nixpkgs.lib.optional (builtins.pathExists platformRoleModule) platformRoleModule;
          featureModules = builtins.filter (module: module != null)
            (map featureModuleFor metadata.features);
        in
        {
          inherit name;
          value = sysConfig.builder {
            system = systemType;
            specialArgs = { inherit inputs unstable autopkgs opencode hackFixes; };
            modules =
              let lib = nixpkgs.lib; in
              machineModules
              ++ userSystemModules
              ++ [
                ./common
                ({ ... }: { _astn.machine = metadata; })
              ]
              ++ roleModules
              ++ featureModules
              ++ [
                sysConfig.systemModule
                sysConfig.hmModule
              ]
              # Add darwin-login-items module for Darwin systems only
              ++ lib.optionals (osType == "darwin") [
                darwin-login-items.darwinModules.default
              ]
              ++ [
                ({ config, pkgs, ... }: {
                  home-manager.useGlobalPkgs = true;
                  home-manager.useUserPackages = true;
                  home-manager.users = userConfigSet;
                  home-manager.backupFileExtension = "hmbak";
                  home-manager.extraSpecialArgs = {
                    inherit unstable autopkgs opencode hunk mcppkgs rex rexSupported govault sandboxHosts;
                    hostName = name;
                  };
                  home-manager.sharedModules = [
                    nixvim.homeModules.nixvim
                    vicinae.homeManagerModules.default
                  ] ++ nixpkgs.lib.optional rexSupported rex.homeManagerModules.default;
                })
              ]
              ++ sharedModules;
          };
        };

      # Build all machines
      machines = map buildMachine validMachines;

      # Convert to attribute set and split by OS type
      machineAttrs = builtins.listToAttrs machines;

      # Split configurations using the same metadata used to build them.
      filterSystems = systemSuffix:
        nixpkgs.lib.filterAttrs
          (name: _:
            nixpkgs.lib.hasSuffix systemSuffix (validateMachine name).system
          )
          machineAttrs;

      # Split by OS type
      nixosConfigs = filterSystems "-linux";
      darwinConfigs = filterSystems "-darwin";
    in
    let
      # Function to create case-insensitive aliases for configurations
      createCaseInsensitiveAliases = configs:
        let
          # Original configurations
          original = configs;

          # Create aliases with different case variations
          createAliases = name: value:
            let
              # Convert to lowercase and uppercase
              lowerName = nixpkgs.lib.strings.toLower name;
              upperName = nixpkgs.lib.strings.toUpper name;
              capitalizedName = nixpkgs.lib.strings.toUpper (builtins.substring 0 1 lowerName) + builtins.substring 1 (builtins.stringLength lowerName) lowerName;

              # Create aliases if they're different from the original name
              aliases = builtins.listToAttrs (
                builtins.filter (x: x.name != name) [
                  { inherit name; inherit value; }
                  { name = lowerName; inherit value; }
                  { name = upperName; inherit value; }
                  { name = capitalizedName; inherit value; }
                ]
              );
            in
            aliases;

          # Create aliases for all configurations
          allAliases = builtins.mapAttrs createAliases original;

          # Merge all aliases
          merged = builtins.foldl' (acc: aliases: acc // aliases) { } (builtins.attrValues allAliases);
        in
        original // merged;

      # Apply case-insensitive aliases
      nixosConfigsWithAliases = createCaseInsensitiveAliases nixosConfigs;
      darwinConfigsWithAliases = createCaseInsensitiveAliases darwinConfigs;
    in
    {
      # Expose our library for other flakes to use
      lib = {
        autoDiscovery = import ./lib/auto-discovery.nix { inherit (nixpkgs) lib; };
        checkHacksFixes = hackFixes;
      };

      checks = builtins.listToAttrs (map
        (system:
          let
            pkgs = nixpkgs.legacyPackages.${system};
          in
          {
            name = system;
            value.nix-hacks = builtins.seq hackFixesSelfTest (pkgs.runCommand "check-nix-hacks" { } ''
              touch "$out"
            '');
          })
        supportedSystems);

      # System configurations with case-insensitive aliases
      nixosConfigurations = nixosConfigsWithAliases;
      darwinConfigurations = darwinConfigsWithAliases;
    };
}
# vim: set tabstop=2 softtabstop=2 shiftwidth=2 expandtab
