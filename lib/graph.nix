{ lib, external }:

{
  targets,
  targetAliases,
  hostPlatform ? null,
}:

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
          outputName = null;
          linkOutputs = [ ];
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

  normalizeUnchecked =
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

  normalize =
    dependency:
    let
      target = normalizeUnchecked dependency;
      platform = target.package.stdenv.hostPlatform or null;
      check =
        target.type == "external"
        && (target.artifact or null) != null
        && hostPlatform != null
        && platform != null;
    in
    assert lib.assertMsg
      (
        !check
        || (
          platform.config == hostPlatform.config && (platform.libc or null) == (hostPlatform.libc or null)
        )
      )
      "cpp.project: ${target.package.name} targets ${platform.config} (${
        platform.libc or "unknown libc"
      }), but the project targets ${hostPlatform.config} (${hostPlatform.libc or "unknown libc"})";
    target;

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
          compileFlags = target.compileFlags or [ ];
          pkgConfigModule = target.pkgConfigModule or null;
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

  # Only canonical project targets can be skipped on repeat visits: external or
  # unregistered declarations with equal identities may have different children.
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
          canonical = target.type != "external" && lib.hasAttr target.name targetAliases;
        in
        if lib.any (entry: entry.key == key) stack then
          throw "cpp.project: dependency cycle: ${
            lib.concatStringsSep " -> " ((map (entry: entry.label) stack) ++ [ (label target) ])
          }"
        else if canonical && lib.hasAttr key state.seen then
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
              entries = state.entries ++ [ { inherit target key edges; } ];
              seen = state.seen // lib.optionalAttrs canonical { ${key} = true; };
            }
            deps;
      visited =
        (lib.foldl' (visit [ ]) {
          entries = [ ];
          seen = { };
        } roots).entries;
      keys = lib.unique (map (entry: entry.key) visited);
      grouped = lib.groupBy (entry: entry.key) visited;
      entries = map (key: {
        target = (lib.head grouped.${key}).target;
        inherit key;
        edges = lib.unique (lib.concatMap (entry: entry.edges) grouped.${key});
      }) keys;
      sorted = lib.toposort (a: b: lib.elem b.key a.edges) entries;
    in
    if sorted ? result then
      map (entry: entry.target) sorted.result
    else
      throw "cpp.project: dependency cycle: ${
        lib.concatStringsSep " -> " (map (entry: label entry.target) sorted.cycle)
      }";

  # Share results only for canonical targets, within this graph instance.
  memoize =
    f:
    let
      cached = lib.mapAttrs (_: target: f target) expandedTargets;
    in
    dependency:
    let
      target = normalize dependency;
    in
    if target.type != "external" && lib.hasAttr target.name targetAliases then
      cached.${targetAliases.${target.name}}
    else
      f target;

  closure = memoize (dependency: traverse (target: target.dependencies) [ dependency ]);

  linkChildren =
    target:
    if (target.linkage or null) == "shared" then
      target.public.dependencies or target.dependencies
    else
      target.dependencies;

  linkClosure = memoize (dependency: traverse linkChildren [ dependency ]);

  # Compile usage traverses public edges only after the first hop. Static
  # linking still needs the complete dependency graph, including private edges.
  publicClosure = memoize (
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
    lib.filter (target: !(target.linkOnly or false)) (traverse publicChildren [ dependency ])
  );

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
