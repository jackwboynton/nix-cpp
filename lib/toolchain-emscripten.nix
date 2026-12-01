{ pkgs }:

{
  emscripten ? pkgs.emscripten,
  base ? pkgs.llvmPackages.stdenv,
  pthreads ? false,
}:
let
  inherit (pkgs) lib;
  # Nixpkgs' platform parser does not yet recognize the Emscripten kernel.
  platform = (lib.systems.elaborate "wasm32-unknown-none") // {
    config = "wasm32-unknown-emscripten";
    system = "wasm32-unknown-emscripten";
    libc = "emscripten";
  };
  setup = ''
    export CC=${emscripten}/bin/emcc CXX=${emscripten}/bin/em++
    export AR=${emscripten}/bin/emar RANLIB=${emscripten}/bin/emranlib
    export NM=${emscripten.llvmEnv}/bin/llvm-nm LD=${emscripten}/bin/emcc
    export EM_CACHE="''${TMPDIR:-/tmp}/nix-cpp-emscripten-cache"
    export EMCC_CFLAGS="''${NIX_CFLAGS_COMPILE:-} ''${EMCC_CFLAGS:-} ${lib.optionalString pthreads "-pthread"}"
    mkdir -p "$EM_CACHE"
  '';
  mesonCross = pkgs.writeText "emscripten-meson-cross.ini" ''
    [binaries]
    c = '${emscripten}/bin/emcc'
    cpp = '${emscripten}/bin/em++'
    ar = '${emscripten}/bin/emar'
    pkg-config = '${pkgs.buildPackages.pkg-config}/bin/pkg-config'
    exe_wrapper = '${pkgs.buildPackages.nodejs}/bin/node'
    [host_machine]
    system = 'emscripten'
    cpu_family = 'wasm32'
    cpu = 'wasm32'
    endian = 'little'
    [properties]
    needs_exe_wrapper = true
  '';
  cross = base.override (old: {
    hostPlatform = platform;
    targetPlatform = platform;
    extraAttrs = (old.extraAttrs or { }) // {
      inherit emscripten;
      stdModuleSource = "${emscripten}/share/emscripten/cache/sysroot/share/libc++/v1/std.cppm";
    };
  });
in
pkgs.stdenvAdapters.overrideMkDerivationArgs (old: {
  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ emscripten ];
  postHook = (old.postHook or "") + setup;
  shellHook = (old.shellHook or "") + setup;
  preConfigure = (old.preConfigure or "") + ''
    export CFLAGS="''${NIX_CFLAGS_COMPILE:-} ''${CFLAGS:-}"
    export CXXFLAGS="''${NIX_CFLAGS_COMPILE:-} ''${CXXFLAGS:-}"
    export LDFLAGS="''${NIX_LDFLAGS:-} ''${LDFLAGS:-}"
    export EM_PKG_CONFIG_PATH="''${PKG_CONFIG_PATH:-}"
    if [[ -x "''${configureScript:-./configure}" ]]; then
      patchShebangs --build "''${configureScript:-./configure}"
      configureScript="${emscripten}/bin/emconfigure ''${configureScript:-./configure}"
    fi
  '';
  cmakeFlags = lib.filter (flag: !(lib.hasPrefix "-DCMAKE_LINKER_TYPE" flag))
    (old.cmakeFlags or [ ]) ++ [
      "-DCMAKE_TOOLCHAIN_FILE=${emscripten}/share/emscripten/cmake/Modules/Platform/Emscripten.cmake"
      "-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH"
      "-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH"
      "-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH"
      "-DCMAKE_POSITION_INDEPENDENT_CODE=ON"
    ];
  mesonFlags = (old.mesonFlags or [ ]) ++ [ "--cross-file=${mesonCross}" ];
  dontStrip = true;
  doCheck = false;
  doInstallCheck = false;
}) cross
