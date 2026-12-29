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
  # Replacing a source list must not render the discarded project's manifest.
  intermediate = project.override {
    targets.app.sources = [ (throw "rendered discarded Ninja manifest") ];
  };
  restored = intermediate.override {
    targets.app.sources = [ "main.cpp" ];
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
  recipes = map (target: builtins.unsafeDiscardOutputDependency target.drvPath) (
    lib.attrValues project.targetPackages ++ lib.attrValues structured.targetPackages
  );
in
assert !(builtins.tryEval intermediate.drvPath).success;
assert restored.devShell.drvPath == project.devShell.drvPath;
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
    for recipe in ${lib.escapeShellArgs recipes}; do
      if grep -Eq -- '-(build\.ninja|cpp-ninja)\.drv' "$recipe"; then
        echo "target still depends on Ninja helper derivations: $recipe" >&2
        exit 1
      fi
    done
    test "$(${project}/bin/app)" = "add(20, 22) = 42"
    test "$(${structured}/bin/app)" = "add(20, 22) = 42"
    test "$(${libraryChanged}/bin/app)" = "add(20, 22) = 42"
    cp -R ${src}/. .
    export NIX_BUILD_CORES=1 NINJA_STATUS='running=%r '
    build app > build.log
    ninja -t clean
    ninja app > ninja.log
    for log in build.log ninja.log; do
      test "$(grep -o '^running=[0-9]*' "$log" | sort -u)" = running=1
    done
    run app > run.log
    grep -q 'add(20, 22) = 42' run.log
    compdb
    grep -q main.cpp compile_commands.json
    build app > rebuild.log
    grep -q 'no work to do' rebuild.log
    touch "$out"
  ''
