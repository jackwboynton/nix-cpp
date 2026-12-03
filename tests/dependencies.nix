{ pkgs, cpp }:
let
  inherit (pkgs) lib;
  # The shared variant deliberately returns a different value. A successful
  # runtime check proves that the exact archive was used, not -l fallback.
  vendor = pkgs.stdenv.mkDerivation {
    name = "dependency-fixture";
    dontUnpack = true;
    buildPhase = ''
      echo 'int leaf() { return 7; }' > leaf.cpp
      echo 'int leaf(); int selected() { return leaf(); }' > selected.cpp
      echo 'int selected() { return 99; }' > shared.cpp
      $CXX -fPIC -c leaf.cpp selected.cpp
      $AR rcs libleaf.a leaf.o
      $AR rcs libselected.a selected.o
      $CXX ${
        if pkgs.stdenv.hostPlatform.isDarwin then "-dynamiclib" else "-shared -fPIC"
      } shared.cpp -o libselected${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}
    '';
    installPhase = ''
      mkdir -p "$out/lib"
      cp *.a *${pkgs.stdenv.hostPlatform.extensions.sharedLibrary} "$out/lib/"
    '';
  };
  leaf = cpp.external {
    package = vendor;
    linkage = "static";
    libraryFile = "lib/libleaf.a";
    definitions.public = [ "LEAF_PRIVATE" ];
  };
  selected = cpp.external {
    package = vendor;
    linkage = "static";
    libraryFile = "lib/libselected.a";
    definitions.public = [ "SELECTED_API" ];
    privateDependencies = [ leaf ];
  };
  source = ./dependencies;
  exact = cpp.project {
    name = "exact-archive";
    src = source;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = [ selected ];
    };
  };
  provider = cpp.project {
    name = "component-provider";
    src = source;
    targets = {
      component = cpp.library {
        name = "component";
        sources = [ "component.cpp" ];
        private.dependencies = [
          selected
          pkgs.fmt
        ];
        pkgConfig = [ "fmt" ];
        public.definitions = [ "COMPONENT_API" ];
      };
      unrelated = cpp.library {
        name = "unrelated";
        sources = [ "component.cpp" ];
        private.dependencies = [
          selected
          pkgs.fmt
        ];
        pkgConfig = [ "fmt" ];
      };
    };
  };
  consumer = cpp.project {
    name = "component-consumer";
    src = source;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "consumer.cpp" ];
      private.dependencies = [ provider.targetPackages.component ];
    };
  };
  graphFor =
    targets:
    (import ../lib/graph.nix {
      inherit lib;
      inherit (cpp) external;
    })
      {
        inherit targets;
        targetAliases = lib.mapAttrs (_: t: t.name) targets;
      };
  nodes = rec {
    a = cpp.library {
      name = "a";
      sources = [ ];
      private.dependencies = [
        b
        c
      ];
    };
    b = cpp.library {
      name = "b";
      sources = [ ];
      private.dependencies = [ d ];
    };
    c = cpp.library {
      name = "c";
      sources = [ ];
      private.dependencies = [ d ];
    };
    d = cpp.library {
      name = "d";
      sources = [ ];
    };
  };
  cycle = rec {
    a = cpp.library {
      name = "a";
      sources = [ ];
      private.dependencies = [ b ];
    };
    b = cpp.library {
      name = "b";
      sources = [ ];
      private.dependencies = [ a ];
    };
  };
  shared = cpp.external {
    package = vendor;
    linkage = "shared";
    libraryFile = "lib/libselected${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}";
    privateDependencies = [ leaf ];
  };
  mixed = cpp.external {
    package = vendor;
    linkage = "static";
    libraryFile = "lib/libselected.a";
    privateDependencies = [ shared ];
  };
  graph = graphFor { };
  component =
    file: dependencies:
    cpp.external {
      package = vendor;
      linkage = "static";
      libraryFile = "lib/${file}.a";
      inherit dependencies;
    };
  # Identical parent identities must not hide different declarations below them.
  repeated = cpp.library {
    name = "repeated";
    sources = [ ];
    private.dependencies =
      map (file: component "parent" [ (component "middle" [ (component file [ ]) ]) ])
        [
          "left"
          "right"
        ];
  };
in
assert
  map (t: t.libraryFile) (lib.tail (graph.linkClosure repeated)) == [
    "lib/parent.a"
    "lib/middle.a"
    "lib/left.a"
    "lib/right.a"
  ];
assert
  map (t: t.name) ((graphFor nodes).linkClosure nodes.a) == [
    "a"
    "b"
    "c"
    "d"
  ];
assert !(builtins.tryEval (builtins.deepSeq ((graphFor cycle).linkClosure cycle.a) true)).success;
assert lib.length (graph.linkClosure mixed) == 2;
assert lib.length (graph.closure mixed) == 3;
assert lib.length (graph.publicClosure selected) == 1;
pkgs.runCommandCC "check-dependency-components"
  {
    nativeBuildInputs = exact.devShell.nativeBuildInputs;
    buildInputs = exact.devShell.buildInputs;
  }
  ''
    ${exact}/bin/app
    ${consumer}/bin/app
    # The same metadata must work in the local Ninja build and compdb.
    cp ${source}/main.cpp .
    build
    build/bin/app
    compdb
    grep -q SELECTED_API compile_commands.json
    if grep -q LEAF_PRIVATE compile_commands.json; then exit 1; fi
    if grep -q libunrelated ${consumer.targetPackages.app.ninjaFile}; then exit 1; fi
    touch "$out"
  ''
