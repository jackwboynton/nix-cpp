{ pkgs, external }:

# Read one component's metadata. Nix still owns package selection and dependency
# edges; pkgconf expands variables and flags without flattening shared boundaries.
args@{
  package,
  module,
  linkage,
  libraryFile ? null,
  dependencies ? [ ],
  privateDependencies ? [ ],
  ...
}:
let
  inherit (pkgs) lib;
  normalize = dep: if lib.isDerivation dep then external { package = dep; } else dep;
  direct = map normalize (dependencies ++ lib.optionals (linkage != "shared") privateDependencies);
  graph = (import ./graph.nix { inherit lib external; }) {
    targets = { };
    targetAliases = { };
  };
  linked = lib.concatMap graph.linkClosure direct;
  packages = [ package ] ++ map (dep: dep.package) linked;
  paths = lib.unique (
    lib.concatMap (pkg: [
      "${lib.getDev pkg}/lib/pkgconfig"
      "${lib.getDev pkg}/share/pkgconfig"
      "${lib.getLib pkg}/lib/pkgconfig"
    ]) packages
  );
  artifact = dep: dep.artifact or null;
  reader = import ./pkg-config-field.nix { pkgs = pkgs.buildPackages; };
  metadata =
    pkgs.buildPackages.runCommand "cpp-${module}-usage"
      {
        nativeBuildInputs = [
          pkgs.buildPackages.python3
          pkgs.buildPackages.pkgconf-unwrapped
          reader
        ];
        config = builtins.toJSON {
          inherit
            module
            linkage
            libraryFile
            paths
            ;
          package = toString (lib.getLib package);
          provided = lib.unique (
            lib.concatMap (
              dep:
              lib.optional ((dep.pkgConfigModule or null) != null) dep.pkgConfigModule ++ (dep.pkgConfig or [ ])
            ) direct
          );
          artifacts = lib.filter (file: file != null) (map artifact linked);
        };
        passAsFile = [ "config" ];
      }
      ''
        python ${./pkg-config.py} "$configPath" "$out"
      '';
in
assert lib.assertMsg (
  linkage == "header-only" || libraryFile != null
) "cpp.pkgConfig: static/shared components require libraryFile";
(external (
  (removeAttrs args [ "module" ])
  // {
    compileFlags = (args.compileFlags or [ ]) ++ [ "@${metadata}/cflags.rsp" ];
    linkFlags = (args.linkFlags or [ ]) ++ [ "@${metadata}/libs.rsp" ];
  }
))
// {
  pkgConfigModule = module;
}
