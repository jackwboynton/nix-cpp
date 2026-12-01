{ lib, external }:

{ targets, targetAliases }:

let
  testTargets =
    lib.mapAttrsToList
      (_: target: {
        name = "${target.name}-tests";
        value = target // {
          type = "executable";
          name = "${target.name}-tests";
          modules = [ ];
          sources = target.testSources or [ ];
          dependencies = if target.type == "library" then [ target ] else target.dependencies;
          testSources = [ ];
          testOf = target;
        };
      })
      (
        lib.filterAttrs (
          _: target:
          (target.type == "library" || target.type == "executable") && (target.testSources or [ ]) != [ ]
        ) targets
      );

  testNames = map (testTarget: testTarget.name) testTargets;
  existingNames = (lib.attrNames targets) ++ (map (target: target.name) (lib.attrValues targets));

  expandedTargets =
    if
      lib.length (lib.unique testNames) != lib.length testNames
      || lib.intersectLists testNames existingNames != [ ]
    then
      throw "cpp.project: generated test target names collide with existing targets or each other"
    else
      targets // (lib.listToAttrs testTargets);

  executables = lib.filterAttrs (_: target: target.type == "executable") expandedTargets;

  allTargets = lib.attrValues expandedTargets;

  normalize =
    dependency:
    if lib.isDerivation dependency then
      external { package = dependency; }
    else if (dependency.type or "") == "external" then
      dependency
    else if lib.hasAttr (dependency.name or "") targetAliases then
      let
        key = targetAliases.${dependency.name};
      in
      if lib.hasAttr key expandedTargets then
        expandedTargets.${key}
      else
        throw "cpp.project: dependency '${dependency.name}' refers to a removed target"
    else
      dependency;

  # Identity excludes dependency edges so recursive declarations can be diagnosed.
  identity =
    target:
    if target.type != "external" then
      "target:${target.name}"
    else
      "external:"
      + builtins.hashString "sha256" (
        builtins.toJSON {
          package = toString target.package;
          inherit (target)
            includes
            definitions
            linkFlags
            linkLibraries
            pkgConfig
            ;
          moduleFiles = target.moduleFiles or [ ];
          linkage = target.linkage or null;
          libraryFile = target.libraryFile or null;
          linkOnly = target.linkOnly or false;
        }
      );

  label =
    target:
    if target.type != "external" then
      target.name
    else
      (target.package.name or (builtins.baseNameOf (toString target.package)))
      + lib.optionalString ((target.libraryFile or null) != null) ":${target.libraryFile}";

  # Visit each declaration once, retaining edges from repeated component references.
  # Topological ordering puts every dependent before its libraries, including diamonds.
  traverse =
    children: roots:
    let
      visit =
        stack: state: dependency:
        let
          target = normalize dependency;
          key = identity target;
          deps = children target;
          edges = map (dep: identity (normalize dep)) deps;
          instance = builtins.toJSON [
            key
            edges
          ];
        in
        if lib.any (entry: entry.key == key) stack then
          throw "cpp.project: dependency cycle: ${
            lib.concatStringsSep " -> " ((map (entry: entry.label) stack) ++ [ (label target) ])
          }"
        else if lib.elem instance state.seen then
          state
        else
          lib.foldl'
            (visit (
              stack
              ++ [
                {
                  inherit key;
                  label = label target;
                }
              ]
            ))
            {
              seen = state.seen ++ [ instance ];
              entries = state.entries ++ [ { inherit target key edges; } ];
            }
            deps;
      visited =
        (lib.foldl' (visit [ ]) {
          seen = [ ];
          entries = [ ];
        } roots).entries;
      keys = lib.unique (map (entry: entry.key) visited);
      entries = map (key: {
        target = (lib.findFirst (entry: entry.key == key) null visited).target;
        inherit key;
        edges = lib.unique (lib.concatMap (entry: lib.optionals (entry.key == key) entry.edges) visited);
      }) keys;
      sorted = lib.toposort (a: b: lib.elem b.key a.edges) entries;
    in
    if sorted ? result then
      map (entry: entry.target) sorted.result
    else
      throw "cpp.project: dependency cycle: ${
        lib.concatStringsSep " -> " (map (entry: label entry.target) sorted.cycle)
      }";

  closure = dependency: traverse (target: target.dependencies) [ dependency ];

  linkChildren =
    target:
    if (target.linkage or null) == "shared" then
      target.public.dependencies or target.dependencies
    else
      target.dependencies;

  linkClosure = dependency: traverse linkChildren [ dependency ];

  # Compile usage traverses public edges only after the first hop. Static
  # linking still needs the complete dependency graph, including private edges.
  publicClosure =
    dependency:
    let
      publicChildren =
        target:
        if target.linkOnly or false then
          [ ]
        else if target ? public then
          target.public.dependencies
        else
          target.dependencies;
    in
    lib.filter (target: !(target.linkOnly or false)) (traverse publicChildren [ dependency ]);

  usageFor = target: [ target ] ++ lib.concatMap publicClosure target.dependencies;

  dependenciesFor = target: lib.tail (linkClosure target);

  externalDependencies = lib.filter (dep: dep.type == "external") (lib.concatMap closure allTargets);

  externalPackages = lib.unique (map (dep: dep.package) externalDependencies);

in
{
  inherit
    testTargets
    expandedTargets
    executables
    allTargets
    normalize
    closure
    linkClosure
    publicClosure
    usageFor
    dependenciesFor
    externalPackages
    ;
}
