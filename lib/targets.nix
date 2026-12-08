{ lib }:

let
  scope = value: {
    includes = value.includes or [ ];
    definitions = value.definitions or [ ];
    dependencies = value.dependencies or [ ];
    headers = value.headers or [ ];
  };

  target =
    type:
    args@{
      name,
      sources,
      cxxFlags ? "",
      module ? null,
      modules ? [ ],
      public ? { },
      private ? { },
      linkFlags ? [ ],
      pkgConfig ? [ ],
      linkLibraries ? [ ],
      testSources ? [ ],
      assets ? [ ],
      outputName ? null,
      linkOutputs ? [ ],
    }:
    let
      public = scope (args.public or { });
      private = scope (args.private or { });
      headers = value: if builtins.isList value then value else [ value ];
      declaredModules =
        if module != null && modules != [ ] then
          throw "cpp.project: use either module or modules, not both"
        else
          lib.optional (module != null) module ++ modules;
      checkedModules = map (
        m:
        if type != "library" then
          throw "cpp.project: only libraries can export modules"
        else if builtins.match "[a-zA-Z_][a-zA-Z0-9_]*([.][a-zA-Z_][a-zA-Z0-9_]*)*" m.name == null then
          throw "cpp.project: invalid module name '${m.name}'"
        else if builtins.elem m.source sources then
          throw "cpp.project: module.source is already in sources"
        else
          m
      ) declaredModules;
      moduleNames = map (m: m.name) checkedModules;
    in
    {
      inherit type;
      linkage = if type == "library" then "static" else null;
      modules =
        if lib.length moduleNames != lib.length (lib.unique moduleNames) then
          throw "cpp.project: module names must be unique within a target"
        else
          checkedModules;
      inherit (args) name sources;
      inherit cxxFlags;
      public = public // {
        includes = public.includes ++ headers public.headers;
        headers = headers public.headers;
      };
      private = private // {
        includes = private.includes ++ headers private.headers;
        headers = headers private.headers;
      };
      dependencies = public.dependencies ++ private.dependencies;
      includes = public.includes ++ private.includes ++ headers public.headers ++ headers private.headers;
      definitions = {
        public = public.definitions;
        private = private.definitions;
      };
      linkFlags = args.linkFlags or [ ];
      pkgConfig = args.pkgConfig or [ ];
      linkLibraries = args.linkLibraries or [ ];
      testSources = args.testSources or [ ];
    }
    // lib.optionalAttrs (type == "executable") {
      assets = args.assets or [ ];
      inherit outputName linkOutputs;
    };

  external =
    {
      package,
      compileFlags ? [ ],
      includes ? [ ],
      linkLibraries ? [ ],
      linkFlags ? [ ],
      dependencies ? [ ],
      privateDependencies ? [ ],
      linkage ? null,
      libraryFile ? null,
      definitions ? {
        public = [ ];
        private = [ ];
      },
      pkgConfig ? [ ],
    }:
    let
      usage = package.cppUsage or { };
      selectedLinkage = if linkage != null then linkage else usage.linkage or null;
      selectedFile = if libraryFile != null then libraryFile else usage.libraryFile or null;
      publicDeps = (usage.dependencies or [ ]) ++ dependencies;
      privateDeps = (usage.privateDependencies or [ ]) ++ privateDependencies;
    in
    assert lib.assertMsg (builtins.elem selectedLinkage [
      null
      "static"
      "shared"
      "header-only"
    ]) "cpp.external: linkage must be static, shared, or header-only";
    assert lib.assertMsg (
      selectedFile == null
      || (
        builtins.isString selectedFile
        && selectedFile != ""
        && !(lib.hasPrefix "/" selectedFile)
        && !(lib.elem ".." (lib.splitString "/" selectedFile))
        && selectedLinkage != null
        && selectedLinkage != "header-only"
      )
    ) "cpp.external: libraryFile requires static/shared linkage and a relative library-output path";
    {
      type = "external";
      inherit package;
      linkage = selectedLinkage;
      libraryFile = selectedFile;
      artifact = if selectedFile == null then null else "${lib.getLib package}/${selectedFile}";
      moduleFiles = usage.moduleFiles or [ ];
      compileFlags = (usage.compileFlags or [ ]) ++ compileFlags;
      pkgConfigModule = usage.pkgConfigModule or null;
      includes = (usage.includes or [ ]) ++ includes;
      linkFlags = (usage.linkFlags or [ ]) ++ linkFlags;
      linkLibraries = (usage.linkLibraries or [ ]) ++ linkLibraries;
      dependencies = publicDeps ++ privateDeps;
      public.dependencies = publicDeps;
      private.dependencies = privateDeps;
      definitions = {
        public = (usage.definitions.public or [ ]) ++ (definitions.public or [ ]);
        private = definitions.private or [ ];
      };
      pkgConfig = (usage.pkgConfig or [ ]) ++ pkgConfig;
    };
in
{
  library = target "library";
  executable = target "executable";
  inherit external;
}
