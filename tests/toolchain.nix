{ pkgs, cpp }:
let
  inherit (pkgs) lib;
  project = cpp.project {
    name = "selected-toolchain";
    stdenv = pkgs.llvmPackages_22.stdenv;
    src = ./toolchain;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = [ pkgs.zlib ];
      pkgConfig = [ "zlib" ];
    };
  };
  graph =
    (import ../lib/graph.nix {
      inherit lib;
      inherit (cpp) external;
    })
      {
        targets = { };
        targetAliases = { };
        hostPlatform = lib.systems.elaborate "x86_64-linux";
      };
  fake =
    platform:
    cpp.external {
      package = pkgs.zlib // {
        stdenv.hostPlatform = lib.systems.elaborate platform;
      };
      linkage = "static";
      libraryFile = "lib/libz.a";
    };
  accepted =
    dep:
    (builtins.tryEval (builtins.deepSeq (map (t: t.artifact) (graph.linkClosure dep)) true)).success;
in
assert accepted (fake "x86_64-linux");
assert !(accepted (fake "aarch64-linux"));
assert
  !(accepted (fake {
    config = "x86_64-unknown-linux-musl";
  }));
pkgs.runCommand "check-project-toolchain"
  {
    nativeBuildInputs = project.devShell.nativeBuildInputs;
    buildInputs = project.devShell.buildInputs;
  }
  ''
    ${project}/bin/app
    # Use the shell's selected compiler, rather than this check's default compiler.
    export CXX=${project.devShell.stdenv.cc}/bin/clang++
    export AR=${project.devShell.stdenv.cc.bintools}/bin/ar
    cp ${./toolchain/main.cpp} main.cpp
    build
    build/bin/app
    compdb
    grep -q clang++ compile_commands.json
    grep -q clang++ ${project.compdb}/compile_commands.json
    touch "$out"
  ''
