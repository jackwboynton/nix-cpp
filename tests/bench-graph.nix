# nix eval --impure --no-eval-cache --file tests/bench-graph.nix --argstr repo "$PWD" digest
{
  repo,
  groups ? 16,
}:
let
  lib = (builtins.getFlake repo).inputs.nixpkgs.lib;
  library = name: dependencies: {
    inherit name dependencies;
    type = "library";
  };
  vendor = i: {
    type = "external";
    package = "vendor-${toString i}";
    includes = [ ];
    definitions = [ ];
    linkFlags = [ ];
    linkLibraries = [ ];
    pkgConfig = false;
    dependencies = [ ];
  };
  core = library "core" [ ];
  components = builtins.genList (
    i:
    let
      name = "group${toString i}";
      leaves = builtins.genList (
        j:
        library "${name}-lib${toString j}" [
          core
          (vendor j)
        ]
      ) 4;
    in
    {
      inherit leaves;
      parent = library name leaves;
    }
  ) groups;
  app = library "app" (map (c: c.parent) components);
  nodes = [
    app
    core
  ]
  ++ lib.concatMap (c: c.leaves ++ [ c.parent ]) components;
  graph =
    import (repo + "/lib/graph.nix")
      {
        inherit lib;
        external = null;
      }
      {
        targets = lib.listToAttrs (map (t: lib.nameValuePair t.name t) nodes);
        targetAliases = lib.genAttrs (map (t: t.name) nodes) lib.id;
      };
  names = ts: map (t: t.name or t.package) ts;
in
{
  digest = builtins.hashString "sha256" (
    builtins.toJSON (
      map (t: [
        (names (graph.closure t))
        (names (graph.linkClosure t))
        (names (graph.publicClosure t))
      ]) nodes
    )
  );
}
