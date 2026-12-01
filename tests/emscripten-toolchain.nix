{ pkgs, cpp }:
let
  emscripten = pkgs.emscripten.override { llvmPackages = pkgs.llvmPackages_23; };
  wasm = cpp.emscriptenStdenv {
    inherit emscripten;
    base = pkgs.llvmPackages_23.stdenv;
    pthreads = true;
  };
  stdenv = pkgs.stdenvAdapters.makeStaticLibraries wasm;
  zlib = (pkgs.zlib.override { inherit stdenv; shared = false; }).overrideAttrs (old: {
    meta = old.meta // { platforms = old.meta.platforms ++ [ stdenv.hostPlatform.system ]; };
  });
  mesonLibrary = stdenv.mkDerivation {
    name = "emscripten-meson-library";
    src = ./emscripten/meson;
    nativeBuildInputs = [ pkgs.meson pkgs.ninja ];
  };
  optimized = cpp.project {
    name = "emscripten-stdenv-lto";
    lto = true;
    inherit stdenv;
    src = ./emscripten;
    cxxFlags = "-std=c++23";
    pkgConfigStatic = true;
    targets = rec {
      std = cpp.library {
        name = "standard-library";
        sources = [ ];
        module = { name = "std"; source = stdenv.stdModuleSource; };
      };
      app = cpp.executable {
        name = "test";
        outputName = "test.js";
        linkOutputs = [ "test.wasm" ];
        sources = [ "main.cpp" ];
        private.dependencies = [ std zlib (cpp.external {
          package = mesonLibrary;
          linkage = "static";
          libraryFile = "lib/libemscripten-answer.a";
        }) ];
        pkgConfig = [ "zlib" ];
      };
    };
  };
  plain = optimized.override { name = "emscripten-stdenv-plain"; lto = false; };
in
pkgs.runCommand "check-emscripten-stdenv" {
  nativeBuildInputs = [ pkgs.buildPackages.pkgconf ];
  buildInputs = plain.devShell.buildInputs;
} ''
  mkdir -p "$out"
  ${pkgs.nodejs}/bin/node ${plain}/bin/test.js | tee "$out/plain.txt"
  ${pkgs.nodejs}/bin/node ${optimized}/bin/test.js | tee "$out/lto.txt"
  test -s ${plain}/bin/test.wasm
  test -s ${optimized}/bin/test.wasm

  # The develop environment is captured in a build sandbox. On shell entry,
  # recompute its writable cache and compiler flags using the current shell.
  ${pkgs.bashInteractive}/bin/bash -e <<'SHELL'
  export EM_CACHE=/unusable-build-sandbox/cache
  ${plain.devShell.shellHook}
  test "$EM_CACHE" = "$TMPDIR/nix-cpp-emscripten-cache"
  "$CXX" -dM -E -x c++ /dev/null > "$out/macros.txt"
  grep -q __EMSCRIPTEN_SHARED_MEMORY__ "$out/macros.txt"
  SHELL
''
