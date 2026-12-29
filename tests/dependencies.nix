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
  overridden = provider.override {
    targets.component = cpp.library {
      name = "component";
      sources = [ "component.cpp" ];
      private.dependencies = [ pkgs.fmt ];
      pkgConfig = [ "fmt" ];
      public.definitions = [ "OVERRIDDEN_API" ];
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
        targetAliases = lib.listToAttrs (lib.mapAttrsToList (key: t: lib.nameValuePair t.name key) targets);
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
  # Resolving d promotes b and c ahead of the unrelated sibling. Both must
  # wait for a, even though it was the last direct dependency declared.
  reordered = nodes // {
    app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = with nodes; [
        d
        (cpp.library {
          name = "sibling";
          sources = [ ];
        })
        b
        c
        a
      ];
    };
  };
  scopedGraph = graphFor {
    shared = nodes.b // {
      linkage = "shared";
    };
    leaf = nodes.d;
  };
  # A small DAG has exponentially many paths, but only twenty-one declarations.
  layered = lib.fix (
    self:
    lib.genAttrs (map toString (lib.range 0 20)) (
      i:
      cpp.library {
        name = "layer-${i}";
        sources = [ ];
        private.dependencies = lib.optionals (i != "0") [
          self.${toString (lib.toInt i - 1)}
          self.${toString (lib.toInt i - 1)}
        ];
      }
    )
  );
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
  mergedCycle = cpp.library {
    name = "merged-cycle";
    sources = [ ];
    private.dependencies = [
      (component "left" [ (component "right" [ ]) ])
      (component "right" [ (component "left" [ ]) ])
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
assert
  map (t: t.name) ((graphFor reordered).linkClosure reordered.app) == [
    "app"
    "a"
    "b"
    "c"
    "d"
    "sibling"
  ];
assert
  map (t: t.name) ((graphFor layered).linkClosure layered."20")
  == map (i: "layer-${toString i}") (lib.reverseList (lib.range 0 20));
assert !(builtins.tryEval (builtins.deepSeq ((graphFor cycle).linkClosure cycle.a) true)).success;
assert !(builtins.tryEval (builtins.deepSeq (graph.linkClosure mergedCycle) true)).success;
assert lib.length (graph.linkClosure mixed) == 2;
assert lib.length (graph.closure mixed) == 3;
assert lib.length (graph.publicClosure selected) == 1;
assert
  map (t: t.name) (scopedGraph.closure nodes.b) == [
    "b"
    "d"
  ];
assert map (t: t.name) (scopedGraph.linkClosure nodes.b) == [ "b" ];
assert map (t: t.name) (scopedGraph.publicClosure nodes.b) == [ "b" ];
assert lib.elem vendor provider.targetPackages.component.buildInputs;
assert !(lib.elem vendor overridden.targetPackages.component.buildInputs);
assert lib.hasInfix "-DSELECTED_API" (
  builtins.readFile provider.targetPackages.component.ninjaFile
);
assert
  !(lib.hasInfix "-DSELECTED_API" (builtins.readFile overridden.targetPackages.component.ninjaFile));
assert lib.hasInfix "-DCOMPONENT_API" (
  builtins.readFile provider.targetPackages.component.ninjaFile
);
assert lib.hasInfix "-DOVERRIDDEN_API" (
  builtins.readFile overridden.targetPackages.component.ninjaFile
);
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
