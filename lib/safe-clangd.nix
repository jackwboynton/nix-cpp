{ pkgs, safe }:

# The release binary can read the LSP transport as source text when a
# transitive import is unresolved. Keep this build independent of the project.
pkgs.llvmPackages.stdenv.mkDerivation {
  pname = "safe-clangd";
  inherit (safe) version;

  src = builtins.fetchGit {
    url = "https://github.com/safe-c-project/safe-c.git";
    ref = "refs/tags/safe-c-v${safe.version}";
    rev = "19a12260d5981746c9125b0f1b85d2a18f81db62";
    shallow = true;
  };
  patches = [ ./clangd-missing-module.patch ];

  nativeBuildInputs = with pkgs; [
    cmake
    ninja
    python3
  ];
  buildInputs = with pkgs; [
    zlib
    zstd
  ];
  cmakeDir = "../llvm";
  cmakeFlags = [
    "-DLLVM_ENABLE_PROJECTS=clang;clang-tools-extra"
    "-DCLANG_ENABLE_CIR=ON"
    "-DLLVM_TARGETS_TO_BUILD=Native"
    # llvm-strings probes for Xcode's iconv even when building just clangd.
    "-DLLVM_TOOL_LLVM_STRINGS_BUILD=OFF"
    "-DLLVM_INCLUDE_TESTS=OFF"
    "-DLLVM_INCLUDE_BENCHMARKS=OFF"
    "-DLLVM_ENABLE_LIBXML2=OFF"
    "-DLLVM_PARALLEL_LINK_JOBS=1"
  ];
  preConfigure = ''
    cmakeFlagsArray+=("-DCLANG_VENDOR=Safe C ${safe.version}" "-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG")
  '';

  ninjaFlags = [ "clangd" ];
  installPhase = ''
    runHook preInstall
    install -Dm755 bin/clangd "$out/bin/clangd"
    # clangd resolves builtin headers relative to its executable.
    mkdir -p "$out/lib"
    ln -s ${safe}/lib/clang "$out/lib/clang"
    runHook postInstall
  '';
}
