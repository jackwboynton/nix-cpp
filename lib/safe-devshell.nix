{ pkgs, devShell, compdb }:
let
  safe = import ./safe-c.nix { inherit pkgs; };

  # Keep the unwrapped clang and linker off PATH. clangd reads the driver
  # arguments directly, so it needs the flags normally added by safec++.
  tools = pkgs.runCommand "safe-cxx-tools" { } ''
    mkdir -p "$out/bin"
    ln -s ${safe}/bin/clangd "$out/bin/clangd"
    ln -s ${safe}/bin/safec++ "$out/bin/safec++"
  '';
  safeCompdb = pkgs.writeShellScriptBin "compdb" ''
    set -eu
    driver="${safe}/bin/clang++ -fsafe-cxx -isystem ${safe}/share/safe-cxx-std"
    ${if pkgs.stdenv.hostPlatform.isDarwin then ''
      driver+=" -isysroot ''${SDKROOT:?missing Darwin SDK} -isystem $SDKROOT/usr/include/c++/v1"
    '' else ''
      driver+=" -stdlib=libc++ -idirafter ${pkgs.glibc.dev}/include"
    ''}
    export NIX_CPP_COMPDB_CXX="$driver"
    exec ${compdb}/bin/compdb "$@"
  '';
in
devShell.overrideAttrs (old: {
  shellHook = (old.shellHook or "") + ''
    export PATH="${safeCompdb}/bin:${tools}/bin:$PATH"
  '';
})
