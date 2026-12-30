let
  pkgEnv = builtins.getEnv "CI_PKG";
  pkg = if pkgEnv == "" then null else pkgEnv;
  zenix = builtins.getFlake (toString ../.);
  inherit (zenix.inputs.nixpkgs) lib;
  zenixLib = import "${zenix}/lib" { inherit lib; };
  policy = builtins.fromJSON (builtins.readFile ./cache.json);

  defaultCache = lib.pipe (builtins.head (zenixLib.cacheSettings zenix).extra-substituters) [
    (lib.removePrefix "https://")
    (lib.removePrefix "http://")
    (lib.splitString ".")
    builtins.head
  ];
  cache = policy.cache or defaultCache;
  runners = policy.runners or { };

  cacheArm64 = builtins.getEnv "CI_CACHE_ARM64" == "true";
  cacheAll = builtins.getEnv "CI_CACHE_ALL" == "true";
  cachedSystems = (policy.systems or [ ]) ++ lib.optionals cacheArm64 (policy.extraSystems or [ ]);

  dedupByDrv =
    sys: attrs:
    lib.foldlAttrs (
      acc: name: drv:
      let
        drvPath = builtins.unsafeDiscardStringContext drv.drvPath;
      in
      if
        !(lib.isDerivation drv)
        || lib.hasSuffix "-unwrapped" name
        || builtins.any (x: x.drvPath == drvPath) acc
      then
        acc
      else
        acc ++ [ { inherit name drvPath sys; } ]
    ) [ ] attrs;

  pkgTargets =
    sys:
    let
      pkgs = zenix.inputs.nixpkgs.legacyPackages.${sys};
      allPkgs = zenixLib.applyOverlay {
        overlay = zenix.overlays.default;
        inherit pkgs;
      };
      overlayFinal = (pkgs // allPkgs) // {
        callPackage = pkgs.newScope overlayFinal;
      };
      pkgOnly = (zenixLib.pkgOverlay "${zenix}/pkgs/${toString pkg}" (toString pkg)) overlayFinal pkgs;
      avail = zenixLib.availablePackages pkgs (builtins.intersectAttrs pkgOnly allPkgs);
    in
    map (x: "packages.${sys}.${x.name}") (dedupByDrv sys avail);

  include = lib.concatLists (
    lib.mapAttrsToList (
      sys: pkgsSet:
      if !(runners ? ${sys}) then
        [ ]
      else
        map (x: {
          name = "${x.name} (${sys})";
          slug = lib.replaceStrings [ "_" "." " " ] [ "-" "-" "-" ] "${x.name}-${sys}";
          system = sys;
          runner = runners.${sys};
          target = "packages.${sys}.${x.name}";
          cache =
            builtins.elem sys cachedSystems
            && (cacheAll || !(builtins.elem x.name (policy.skipPackages or [ ])));
        }) (dedupByDrv sys pkgsSet)
    ) (zenix.packages or { })
  );
in
if pkg != null then
  pkgTargets builtins.currentSystem
else
  {
    inherit cache include;
    inherit (policy) pushFilter;
  }
