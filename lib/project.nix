{ pkgs, targetsLib }:

let
  inherit (pkgs) lib;
  inherit (targetsLib) external;

  targetAliasesFor =
    targets:
    let
      names = map (target: target.name) (lib.attrValues targets);
    in
    if lib.length (lib.unique names) != lib.length names then
      throw "cpp.project: target names must be unique"
    else
      lib.listToAttrs (
        lib.mapAttrsToList (key: target: {
          name = target.name;
          value = key;
        }) targets
      );

  project = projectArgs: buildProject projectArgs (targetAliasesFor projectArgs.targets);

  buildProject =
    projectArgs: targetAliases:
    let
      inherit (projectArgs)
        name
        src
        targets
        ;

      toolchain = (import ./toolchain.nix { inherit pkgs; }) (
        (projectArgs.toolchain or { })
        // {
          base = projectArgs.stdenv or pkgs.stdenv;
          optimization = projectArgs.optimization or 2;
          lto = projectArgs.lto or false;
        }
      );

      version = projectArgs.version or "0.1.0";
      cxxFlags = projectArgs.cxxFlags or toolchain.languageDefaults.cxxFlags;
      objcFlags = projectArgs.objcFlags or toolchain.languageDefaults.objcFlags;
      objcxxFlags = projectArgs.objcxxFlags or toolchain.languageDefaults.objcxxFlags;
      pkgConfigStatic = projectArgs.pkgConfigStatic or false;
      pkgConfigTool =
        if pkgConfigStatic then pkgs.buildPackages.pkgconf else pkgs.buildPackages.pkg-config;

      graph = (import ./graph.nix { inherit lib external; }) {
        inherit targets targetAliases;
        inherit (toolchain.stdenv) hostPlatform;
      };

      inherit (graph)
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

      ninja = (import ./ninja.nix { inherit pkgs; }) {
        inherit
          toolchain
          expandedTargets
          executables
          allTargets
          closure
          linkClosure
          usageFor
          dependenciesFor
          cxxFlags
          objcFlags
          objcxxFlags
          pkgConfigStatic
          exeSuffix
          ;
      };

      inherit (ninja) ninjaFile;

      moduleSupport = (import ./modules.nix { inherit pkgs lib; }) {
        inherit toolchain usageFor;
        dependencyModulePath = installedModulePath;
      };
      installedModulePath =
        target: module:
        "${targetPackages.${targetAliases.${target.name}}}/lib/modules/${moduleSupport.moduleFile module}";

      exeSuffix = toolchain.stdenv.hostPlatform.extensions.executable or "";

      sources = (import ./sources.nix { inherit lib; }) {
        inherit src usageFor;
      };

      installedDependency =
        dependency:
        let
          target = normalize dependency;
        in
        if target.type == "external" then target else targetPackages.${targetAliases.${target.name}};

      installedUsage = target: {
        linkage = "static";
        libraryFile = "lib/lib${target.name}.a";
        includes = [ "${targetPackages.${targetAliases.${target.name}}}/include" ];
        definitions.public = target.public.definitions;
        inherit (target) pkgConfig linkFlags linkLibraries;
        dependencies = map installedDependency target.public.dependencies;
        privateDependencies = map installedDependency target.private.dependencies;
        moduleFiles = map (module: {
          inherit (module) name;
          path = installedModulePath target module;
        }) target.modules;
      };

      targetPackages = lib.mapAttrs (
        key: target:
        let
          selected = {
            ${key} = target;
          };
          targetNinja = (import ./ninja.nix { inherit pkgs; }) {
            inherit
              toolchain
              closure
              linkClosure
              usageFor
              dependenciesFor
              cxxFlags
              objcFlags
              objcxxFlags
              pkgConfigStatic
              exeSuffix
              ;
            expandedTargets = selected;
            executables = lib.filterAttrs (_: t: t.type == "executable") selected;
            allTargets = [ target ];
            inherit (sources) pathFor;
            dependencyModulePath = installedModulePath;
            libraryPathFor =
              dependency: "${targetPackages.${targetAliases.${dependency.name}}}/lib/lib${dependency.name}.a";
          };
          packages = lib.unique (
            map (dep: dep.package) (lib.filter (dep: dep.type == "external") (closure target))
          );
        in
        toolchain.stdenv.mkDerivation {
          pname = target.name;
          inherit version;
          src = sources.sourceFor target;
          strictDeps = true;
          nativeBuildInputs = [
            pkgs.buildPackages.ninja
            pkgConfigTool
          ]
          ++ (projectArgs.nativeBuildInputs or [ ]);
          buildInputs = packages;
          preBuild = projectArgs.preBuild or "";
          # Plain strip rewrites slim GCC LTO archive indexes without the plugin.
          dontStrip = target.type == "library" && toolchain.ranlibTool == "gcc-ranlib";
          dontConfigure = true;
          ninjaText = targetNinja.ninjaText;
          passAsFile = [ "ninjaText" ];
          passthru = {
            ninjaFile = targetNinja.ninjaFile;
          }
          // lib.optionalAttrs (target.type == "library") {
            cppUsage = installedUsage target;
          };

          buildPhase = ''
            runHook preBuild
            ${targetNinja.configure}
            ${pkgs.buildPackages.ninja}/bin/ninja -j "$NIX_BUILD_CORES"
            runHook postBuild
          '';

          installPhase = ''
            runHook preInstall
            mkdir -p "$out"
            ${lib.optionalString ((target.modules or [ ]) != [ ]) ''
              mkdir -p "$out/lib/modules"
              cp ${lib.escapeShellArgs (map moduleSupport.localModulePath target.modules)} "$out/lib/modules/"
            ''}
            for directory in bin lib; do
              if [ -d "build/$directory" ]; then
                mkdir -p "$out/$directory"
                cp -R "build/$directory/." "$out/$directory/"
              fi
            done
            ${lib.concatMapStringsSep "\n" (headers: ''
              mkdir -p "$out/include"
              cp -R ${lib.escapeShellArg (sources.pathFor headers)}/. "$out/include/"
            '') (target.public.headers or [ ])}
            runHook postInstall
          '';
        }
      ) expandedTargets;

      projectDrv =
        # Selecting .override must leave the original manifest unevaluated.
        pkgs.buildPackages.symlinkJoin {
          name = "${name}-${version}";
          pname = name;
          inherit version;
          # Validate cross-target outputs when the aggregate is demanded.
          paths = builtins.seq ninja.ninjaText (lib.attrValues targetPackages);
          postBuild = projectArgs.postBuild or "";
          passthru = {
            targets = expandedTargets;
            inherit ninjaFile targetPackages;

            compdb = toolchain.stdenv.mkDerivation {
              name = "${name}-compdb";
              inherit src;
              nativeBuildInputs = [
                pkgConfigTool
                ninja.compdb
              ]
              ++ (projectArgs.nativeBuildInputs or [ ]);
              buildInputs = externalPackages;
              strictDeps = true;
              phases = [ "buildPhase" ];
              buildPhase = ''
                mkdir -p "$out"
                cp -rs "$src"/. "$out"/
                cd "$out"
                compdb
              '';
            };

            # The aggregate is just a set of components; each retains its own
            # artifact, public compile interface and private link dependencies.
            cppUsage.dependencies = map installedDependency (lib.filter (t: t.type == "library") allTargets);

            tests = pkgs.runCommand "test-${name}" { } ''
              ${lib.concatMapStringsSep "\n" (
                testTarget: lib.escapeShellArg "${projectDrv}/bin/${testTarget.name}${exeSuffix}"
              ) testTargets}
              touch "$out"
            '';

            safeDevShell = import ./safe-devshell.nix {
              hasModules = lib.any (target: (target.modules or [ ]) != [ ]) allTargets;
              pkgs = pkgs.buildPackages;
              inherit (projectDrv) devShell;
              inherit (ninja) compdb;
            };

            devShell = (import ./devshell.nix { inherit pkgs; }) {
              inherit
                expandedTargets
                executables
                externalPackages
                exeSuffix
                pkgConfigTool
                ;
              ninjaCommand = ninja.command;
              inherit (ninja) compdb shellNinja;
              inherit (toolchain) stdenv;
            };
          };
        };
    in
    projectDrv
    // {
      override =
        changes:
        let
          patch = if builtins.isFunction changes then changes projectArgs else changes;
          nextArgs = lib.recursiveUpdate projectArgs patch;
          nextAliases = targetAliasesFor nextArgs.targets;
          aliasConflicts = lib.filter (
            alias: lib.hasAttr alias targetAliases && targetAliases.${alias} != nextAliases.${alias}
          ) (lib.attrNames nextAliases);
          aliases =
            if aliasConflicts != [ ] then
              throw "cpp.project: target names cannot be reused after an override"
            else
              targetAliases // nextAliases;
        in
        buildProject nextArgs aliases;
    };

in
{
  inherit project;
}
