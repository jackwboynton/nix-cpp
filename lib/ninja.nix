{ pkgs }:

{
  toolchain,
  expandedTargets,
  executables,
  allTargets,
  closure,
  linkClosure,
  usageFor,
  dependenciesFor,
  cxxFlags,
  objcFlags,
  objcxxFlags,
  exeSuffix,
  pkgConfigStatic ? false,
  pathFor ? (path: if builtins.isPath path then "${path}" else toString path),
  libraryPathFor ? (target: "build/lib/lib${target.name}.a"),
  dependencyModulePath ? (_dep: module: "build/modules/${module.name}.${toolchain.moduleExtension}"),
}:

let
  inherit (pkgs) lib;
  pathString = pathFor;

  targetCxxFlags = target: lib.optionalString ((target.cxxFlags or "") != "") " ${target.cxxFlags}";

  compileFlags = lib.escapeShellArgs toolchain.compileFlags;
  linkFlags = lib.escapeShellArgs toolchain.linkFlags;
  pkgConfigCommand =
    if pkgConfigStatic then
      "${lib.getExe pkgs.buildPackages.pkgconf} --static"
    else
      ''"$''${PKG_CONFIG:-pkg-config}"'';
  archiveCommand =
    if toolchain.archiveTool == "gcc-ar" then
      lib.escapeShellArg "${lib.getBin toolchain.stdenv.cc.cc}/bin/${toolchain.stdenv.cc.targetPrefix}gcc-ar"
    else if toolchain.archiveTool == "llvm-ar" then
      lib.escapeShellArg "${
        lib.getBin
          pkgs.buildPackages."llvmPackages_${lib.versions.major toolchain.stdenv.cc.cc.version}".llvm
      }/bin/llvm-ar"
    else if toolchain.archiveTool == "ar" then
      "$$AR"
    else
      lib.escapeShellArg toolchain.archiveTool;

  pkgConfigFor = target: lib.unique (lib.concatMap (dep: dep.pkgConfig or [ ]) (linkClosure target));
  compilePkgConfigFor =
    target: lib.unique (lib.concatMap (dep: dep.pkgConfig or [ ]) (usageFor target));

  hasPkgConfig = target: pkgConfigFor target != [ ] || compilePkgConfigFor target != [ ];

  pkgConfigFile = mode: target: "build/deps/${target.name}.${mode}.rsp";

  pkgConfigFlags =
    mode: target: lib.optionalString (hasPkgConfig target) "@${pkgConfigFile mode target}";

  pkgConfigDependency =
    mode: target: lib.optionalString (hasPkgConfig target) " | ${pkgConfigFile mode target}";

  pkgConfigRule =
    target:
    let
      modules = pkgConfigFor target;
      # Package paths in the command invalidate cached flags when dependencies change.
      paths = lib.concatMap (dep: [
        "${lib.getDev dep.package}/lib/pkgconfig"
        "${lib.getDev dep.package}/share/pkgconfig"
      ]) (lib.filter (dep: dep.type == "external") (closure target));
    in
    lib.optionalString (hasPkgConfig target) ''
      build ${pkgConfigFile "cflags" target} ${pkgConfigFile "libs" target}: pkg_config
        modules = ${lib.escapeShellArgs modules}
        compile_modules = ${lib.escapeShellArgs (compilePkgConfigFor target)}
        pcpath = ${lib.escapeShellArg (lib.concatStringsSep ":" (lib.unique paths))}
        cflags = ${pkgConfigFile "cflags" target}
        libs = ${pkgConfigFile "libs" target}
    '';

  flagsFor =
    target:
    let
      related = usageFor target;

      projectIncludes = lib.unique (
        target.includes
        ++ lib.concatMap (t: if t ? public then t.public.includes else t.includes) (
          lib.filter (t: t.type != "external") (lib.tail related)
        )
      );
      externalIncludes = lib.unique (
        lib.concatMap (t: [ "${lib.getDev t.package}/include" ] ++ t.includes) (
          lib.filter (t: t.type == "external") related
        )
      );

      definitions = lib.unique (
        target.definitions.private ++ lib.concatMap (t: t.definitions.public) related
      );
    in
    lib.concatStringsSep " " (
      (map (inc: "-I${lib.escapeShellArg (pathString inc)}") projectIncludes)
      ++ (map (inc: "-isystem ${lib.escapeShellArg (pathString inc)}") externalIncludes)
      ++ (map (def: "-D${lib.escapeShellArg def}") definitions)
      ++ lib.concatMap (t: t.compileFlags or [ ]) related
      ++ [ (pkgConfigFlags "cflags" target) ]
    );

  linkFlagsFor =
    target:
    let
      related = lib.tail (linkClosure target);
      libraryFlags =
        dep:
        lib.optional (dep.type == "library") (lib.escapeShellArg (libraryPathFor dep))
        ++ lib.optional ((dep.artifact or null) != null) (lib.escapeShellArg dep.artifact)
        ++ (dep.linkFlags or [ ])
        ++ map (name: "-l${lib.escapeShellArg name}") (dep.linkLibraries or [ ]);
    in
    lib.concatStringsSep " " (
      (target.linkFlags or [ ])
      ++ map (name: "-l${lib.escapeShellArg name}") (target.linkLibraries or [ ])
      ++ lib.concatMap libraryFlags related
      ++ [ (pkgConfigFlags "libs" target) ]
    );

  objectsFor = target: lib.imap0 (i: _: "build/obj/${target.name}/${toString i}.o") target.sources;

  compileDeps =
    target: entries:
    let
      paths =
        lib.unique (
          lib.concatMap (
            m: [ m.path ] ++ lib.optional (toolchain.stdenv.cc.isGNU or false) (modules.localModulePath m)
          ) entries
        )
        ++ lib.optional (hasPkgConfig target) (pkgConfigFile "cflags" target);
    in
    lib.optionalString (paths != [ ]) " | ${lib.concatStringsSep " " paths}";

  modules = (import ./modules.nix { inherit pkgs lib; }) {
    inherit toolchain usageFor dependencyModulePath;
  };

  # GCC records relative paths to sibling BMIs; restore those paths for installed dependencies.
  stagedModules =
    if toolchain.stdenv.cc.isGNU or false then
      lib.unique (
        lib.concatMap (
          target: lib.filter (m: m.path != modules.localModulePath m) (modules.moduleInputs target [ ])
        ) allTargets
      )
    else
      [ ];

  moduleRules =
    target:
    lib.concatStringsSep "\n" (
      lib.imap0 (
        i: module:
        let
          imports = modules.moduleInputs target (lib.take i target.modules);
          bmi = modules.localModulePath module;
          isGcc = toolchain.stdenv.cc.isGNU or false;
          mappings =
            imports
            ++ lib.optional isGcc {
              inherit (module) name;
              path = bmi;
            };
        in
        ''
          build ${modules.moduleObject target i} | ${bmi}: compile_module ${pathString module.source}${compileDeps target imports}
            interface_flags = ${
              if isGcc then "-x c++" else "-x c++-module -fmodules-embed-all-files -fmodule-output=${bmi}"
            }
            flags = ${compileFlags} ${cxxFlags}${targetCxxFlags target} ${flagsFor target} ${modules.moduleFlags mappings}${
              lib.optionalString (
                !isGcc
                && lib.elem module.name [
                  "std"
                  "std.compat"
                ]
              ) " -Wno-reserved-module-identifier"
            }
        ''
      ) (target.modules or [ ])
    );

  outputFor =
    target:
    if target.type == "library" then
      "build/lib/lib${target.name}.a"
    else
      "build/bin/${
        if (target.outputName or null) != null then target.outputName else "${target.name}${exeSuffix}"
      }";

  compileRules =
    target:
    let
      targetFlags = flagsFor target;
      targetImports = modules.moduleInputs target (target.modules or [ ]);
      targetDeps = compileDeps target targetImports;
      objcDeps = compileDeps target [ ];
    in
    lib.concatStringsSep "\n" (
      lib.imap0 (
        i: source:
        let
          path = pathString source;
          objc = lib.hasSuffix ".m" path;
          deps = if objc then objcDeps else targetDeps;
          imports = if objc then [ ] else targetImports;
          languageFlags =
            if lib.hasSuffix ".mm" path then
              "${cxxFlags} ${objcxxFlags}${targetCxxFlags target}"
            else if objc then
              objcFlags
            else
              cxxFlags + targetCxxFlags target;
        in
        ''
          build build/obj/${target.name}/${toString i}.o: compile ${path}${deps}
            flags = ${compileFlags} ${languageFlags} ${targetFlags} ${modules.moduleFlags imports}
        ''
      ) target.sources
    );

  targetRules =
    key: target:
    let
      dependencies = dependenciesFor target;
      libraries = map libraryPathFor (lib.filter (t: t.type == "library") dependencies);
      artifacts = map (t: t.artifact) (lib.filter (t: (t.artifact or null) != null) dependencies);
      assets = target.assets or [ ];
      assetStamp = "build/.${target.name}-assets";
      assetPath =
        asset:
        let
          path = pathString asset;
        in
        if lib.hasPrefix "/" path then path else "./${path}";
      assetCopies = lib.concatStringsSep " && " (
        map (
          asset:
          "rm -rf ${
            lib.escapeShellArg ("build/bin/" + builtins.baseNameOf asset)
          } && cp -R ${lib.escapeShellArg (assetPath asset)} build/bin"
        ) assets
      );

      inputs =
        objectsFor target
        ++ lib.imap0 (i: _: modules.moduleObject target i) (target.modules or [ ])
        ++ (if target.type == "executable" then libraries ++ artifacts else [ ]);
      assetDependency = if target.type == "executable" && assets != [ ] then " || ${assetStamp}" else "";
      assetRule =
        if target.type != "executable" || assets == [ ] then
          ""
        else
          ''
            build ${assetStamp}: copy_assets | always_assets
              copies = ${assetCopies}
          '';

      rule = if target.type == "library" then "archive" else "link";
      sidecars = map (name: "build/bin/${name}") (target.linkOutputs or [ ]);
    in
    ''
      ${pkgConfigRule target}
      ${moduleRules target}
      ${compileRules target}
      ${assetRule}

      build ${outputFor target}${
        lib.optionalString (sidecars != [ ]) " | ${lib.concatStringsSep " " sidecars}"
      }: ${rule} ${lib.concatStringsSep " " inputs}${
        lib.optionalString (target.type == "executable") (pkgConfigDependency "libs" target)
      }${assetDependency}
      ${lib.optionalString (target.type == "executable") (
        "  objects = ${
            lib.escapeShellArgs (
              objectsFor target ++ lib.imap0 (i: _: modules.moduleObject target i) (target.modules or [ ])
            )
          }\n"
        + "  binary = ${lib.escapeShellArg (outputFor target)}\n"
        + "  verify_outputs = ${
            if sidecars == [ ] then
              ":"
            else
              lib.concatMapStringsSep " && " (path: "test -f ${lib.escapeShellArg path}") sidecars
          }\n"
        + "  ldflags = ${linkFlags} ${linkFlagsFor target}\n"
      )}
      build ${key}: phony ${outputFor target}
    '';

  assetNameConflict = lib.any (
    target:
    lib.any (
      asset:
      lib.elem (builtins.baseNameOf asset) (
        lib.concatMap (exe: [ (builtins.baseNameOf (outputFor exe)) ] ++ (exe.linkOutputs or [ ])) (
          lib.attrValues executables
        )
      )
    ) (target.assets or [ ])
  ) (lib.attrValues executables);

  executableFiles = lib.concatMap (
    target:
    [
      (if (target.outputName or null) != null then target.outputName else "${target.name}${exeSuffix}")
    ]
    ++ (target.linkOutputs or [ ])
  ) (lib.attrValues executables);

  ninjaText =
    if
      lib.any (
        name:
        builtins.match "[a-zA-Z0-9_+.-]+" name == null
        || lib.elem name [
          "."
          ".."
        ]
      ) executableFiles
    then
      throw "cpp.project: executable output names must be plain filenames"
    else if lib.length executableFiles != lib.length (lib.unique executableFiles) then
      throw "cpp.project: executable output filenames must be unique"
    else if assetNameConflict then
      throw "cpp.project: asset directory names cannot match executable filenames"
    else
      ''
        rule pkg_config
          command = export PKG_CONFIG_PATH=$pcpath"$''${PKG_CONFIG_PATH:+:$''${PKG_CONFIG_PATH}}" && mkdir -p $$(dirname $cflags) && { if [ -z "$compile_modules" ]; then :; else ${pkgConfigCommand} --cflags $compile_modules; fi; } > $cflags.tmp && { if [ -z "$modules" ]; then :; else ${pkgConfigCommand} --libs $modules; fi; } > $libs.tmp && mv $cflags.tmp $cflags && mv $libs.tmp $libs
          description = PKG_CONFIG $modules

        rule compile
          command = $cxx $flags -MMD -MF $out.d -c $in -o $out
          description = CXX $in
          depfile = $out.d
          deps = gcc

        rule compile_module
          command = $cxx $flags $interface_flags -MMD -MF $out.d -c $in -o $out
          description = CXX_MODULE $in
          depfile = $out.d
          deps = gcc

        rule stage_module
          command = mkdir -p $$(dirname $out) && ln -sfn "$in" "$out"
          description = MODULE_PATH $out

        rule archive
          command = mkdir -p $$(dirname $out) && ${archiveCommand} rcs $out $in
          description = AR $out

        rule link
          command = mkdir -p $$(dirname $binary) && $cxx $objects $ldflags -o $binary && $verify_outputs
          description = LINK $out

        rule copy_assets
          command = mkdir -p $$(dirname $out) build/bin && $copies && touch $out
          description = COPY_ASSETS $out

        build always_assets: phony

        ${lib.concatMapStrings (m: ''
          build ${modules.localModulePath m}: stage_module ${m.path}
        '') stagedModules}

        ${lib.concatStringsSep "\n" (lib.mapAttrsToList targetRules expandedTargets)}


        default ${
          lib.concatStringsSep " " (map outputFor (lib.filter (t: t.type != "external") allTargets))
        }
      '';
in
rec {
  inherit ninjaText;
  ninjaFile = pkgs.writeText "build.ninja" ninjaText;
  compdb = pkgs.buildPackages.writeShellScriptBin "compdb" ''
    set -euo pipefail
    ${lib.optionalString (compdbDependencies != [ ]) ''
      ${command} ${lib.escapeShellArgs compdbDependencies}
    ''}
    flags=()
    for file in build/deps/*.cflags.rsp; do
      if [ -f "$file" ]; then
        flags+=("@$file" "$(<"$file")")
      fi
    done
    ${command} -t compdb compile compile_module \
      | ${lib.getExe pkgs.buildPackages.jq} --arg driver "''${NIX_CPP_COMPDB_CXX:-}" --args '
          ($ARGS.positional | [range(0; length; 2) as $i | {key: .[$i], value: .[$i+1]}] | from_entries) as $flags
          | map(.command |= gsub("(?<rsp>@build/deps/[^ ]+[.]cflags[.]rsp)"; $flags[.rsp] // .rsp))
          # clangd builds modules from the interface entries. Native PCMs
          # and GCC mapper files belong to the build compiler.
          | if $driver == "" then . else
              map(.command |= (
                sub("^[^ ]+"; $driver)
                | gsub(" +\\x27?-fmodule-(file|output)=[^ ]+"; "")
                | gsub(" +-fmodules-embed-all-files(?= |$)"; "")
                | gsub(" +-fmodules(-ts)? -fmodule-mapper=[^ ]+ -Mno-modules"; "")
              ))
            end
        ' -- "''${flags[@]}" > compile_commands.json
  '';
  compdbDependencies =
    map (pkgConfigFile "cflags") (lib.filter hasPkgConfig allTargets)
    ++ lib.concatMap (target: map modules.localModulePath (target.modules or [ ])) allTargets
    ++ map modules.localModulePath stagedModules;

  # Share compiler selection between derivation builds and development commands.
  configure = ''
    cxx=$(command -v "''${CXX:?CXX must be set}")
    {
      printf 'cxx = %s\n' "$cxx"
      if [ -n "''${ninjaTextPath:-}" ]; then
        cat "$ninjaTextPath"
      else
        # Structured attributes provide the text as a shell variable.
        printf '%s' "$ninjaText"
      fi
    } > build.ninja
  '';

  shellNinja = pkgs.buildPackages.writeShellScriptBin "ninja" ''
    exec ${pkgs.buildPackages.ninja}/bin/ninja -j "''${NIX_BUILD_CORES:-1}" "$@"
  '';

  command = pkgs.buildPackages.writeShellScript "cpp-ninja" ''
    set -eu
    ninjaTextPath=${ninjaFile}
    ${configure}
    exec ${shellNinja}/bin/ninja "$@"
  '';
}
