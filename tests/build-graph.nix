{ pkgs, cpp }:
let
  inherit (pkgs) lib;
  src = ../examples/libraries;
  project = cpp.project {
    name = "build-graph";
    inherit src;
    cxxFlags = "-std=c++23";
    targets = rec {
      math = cpp.library {
        name = "math";
        sources = [ "math.cpp" ];
        public.includes = [ "inc" ];
        public.definitions = [ "MATH_PUBLIC=42" ];
        private.definitions = [ "MATH_PRIVATE=1234" ];
      };
      app = cpp.executable {
        name = "app";
        sources = [ "main.cpp" ];
        private.dependencies = [ math ];
      };
      unrelated = math // {
        name = "unrelated";
      };
    };
  };
  structured = project.override {
    stdenv = pkgs.stdenvAdapters.addAttrsToDerivation {
      __structuredAttrs = true;
    } pkgs.stdenv;
  };
  unrelatedChanged = project.override {
    targets.unrelated.definitions.private = [ "MATH_PRIVATE=5678" ];
  };
  libraryChanged = project.override {
    targets.math.definitions.private = [ "MATH_PRIVATE=5678" ];
  };
  # Read the recipes without realising their outputs.
  noHelpers =
    target:
    let
      recipe = builtins.readFile (builtins.unsafeDiscardOutputDependency target.drvPath);
    in
    !(lib.hasInfix "-build.ninja.drv" recipe || lib.hasInfix "-cpp-ninja.drv" recipe);
in
assert lib.all noHelpers (lib.attrValues project.targetPackages);
assert lib.all noHelpers (lib.attrValues structured.targetPackages);
assert project.targetPackages.math.drvPath == unrelatedChanged.targetPackages.math.drvPath;
assert project.targetPackages.app.drvPath == unrelatedChanged.targetPackages.app.drvPath;
assert project.targetPackages.unrelated.drvPath != unrelatedChanged.targetPackages.unrelated.drvPath;
assert project.targetPackages.math.drvPath != libraryChanged.targetPackages.math.drvPath;
assert project.targetPackages.app.drvPath != libraryChanged.targetPackages.app.drvPath;
assert project.targetPackages.unrelated.drvPath == libraryChanged.targetPackages.unrelated.drvPath;
pkgs.runCommandCC "check-build-graph"
  {
    nativeBuildInputs = project.devShell.nativeBuildInputs;
  }
  ''
    test "$(${project}/bin/app)" = "add(20, 22) = 42"
    test "$(${structured}/bin/app)" = "add(20, 22) = 42"
    test "$(${libraryChanged}/bin/app)" = "add(20, 22) = 42"
    cp -R ${src}/. .
    build app
    run app > run.log
    grep -q 'add(20, 22) = 42' run.log
    compdb
    grep -q main.cpp compile_commands.json
    build app > rebuild.log
    grep -q 'no work to do' rebuild.log
    touch "$out"
  ''
