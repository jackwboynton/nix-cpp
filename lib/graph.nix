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
        active: path: parent: state: dependency:
        let
          target = normalize dependency;
          key = identity target;
          seen = state.nodes ? ${key};
          canonical = target.type != "external" && targetAliases ? ${target.name};
          edges = state.edges ++ lib.optional (parent != null) { inherit key parent; };
        in
        if active ? ${key} then
          throw "cpp.project: dependency cycle: ${lib.concatStringsSep " -> " (path ++ [ (label target) ])}"
        else if seen && canonical then
          state // { inherit edges; }
        else
          lib.foldl' (visit (active // { ${key} = true; }) (path ++ [ (label target) ]) key) {
            inherit edges;
            keys = if seen then state.keys else state.keys ++ [ key ];
            nodes = if seen then state.nodes else state.nodes // { ${key} = target; };
          } (children target);
      graph = lib.foldl' (visit { } [ ] null) {
        nodes = { };
        keys = [ ];
        edges = [ ];
      } roots;

      # Index dependents once. Match lib.toposort's tie breaking: only partition
      # the remaining list when a library must wait for a dependent.
      incoming = lib.groupBy (edge: edge.key) graph.edges;
      sort =
        done: keys:
        let
          next =
            stack: key: rest:
            let
              pending = builtins.filter (edge: !(done ? ${edge.parent})) (incoming.${key} or [ ]);
              blockers = builtins.listToAttrs (
                map (edge: {
                  name = edge.parent;
                  value = true;
                }) pending
              );
              parts = builtins.partition (k: blockers ? ${k}) rest;
            in
            if pending == [ ] then
              [ graph.nodes.${key} ] ++ sort (done // { ${key} = true; }) (stack ++ rest)
            else if lib.any (k: blockers ? ${k}) stack then
              throw "cpp.project: dependency cycle: ${
                lib.concatStringsSep " -> " (map (k: label graph.nodes.${k}) (lib.reverseList stack ++ [ key ]))
              }"
            else
              next ([ key ] ++ stack) (lib.head parts.right) (lib.tail parts.right ++ parts.wrong);
        in
        if keys == [ ] then [ ] else next [ ] (lib.head keys) (lib.tail keys);
    in
    sort { } graph.keys;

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
