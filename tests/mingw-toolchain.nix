{ pkgs }:
let
  cross = pkgs.pkgsCross.mingw-ucrt-x86_64-llvm;
  base = cross.stdenv;
  stdenv = (import ../lib/toolchain-mingw.nix { pkgs = cross; }) {
    llvmPackages = cross.buildPackages.llvmPackages_23;
  };
in
assert stdenv.cc.libcxx == base.cc.libcxx;
assert stdenv.cc.libc == base.cc.libc;
stdenv.mkDerivation {
  name = "check-mingw-toolchain";
  dontUnpack = true;
  dontConfigure = true;
  dontStrip = true;
  buildPhase = ''
    cat > resource.rc <<'EOF'
    #include <winresrc.h>
    #ifndef _WIN32
    #error resource preprocessing did not target Windows
    #endif
    1 RCDATA { 1, 2, 3 }
    EOF
    ${stdenv.cc}/bin/${stdenv.cc.targetPrefix}windres -i resource.rc -o resource.o --output-format=coff
    cat > main.cpp <<'EOF'
    #include <iostream>
    #include <string>
    #include <windows.h>
    int main() {
      std::string text = "resource test";
      std::cout << text;
      return text.size() == 13 && FindResourceA(nullptr, MAKEINTRESOURCEA(1), MAKEINTRESOURCEA(10)) ? 0 : 1;
    }
    EOF
    $CXX -std=c++20 main.cpp resource.o -o app.exe
    ${cross.buildPackages.llvmPackages_23.llvm}/bin/llvm-readobj --coff-imports app.exe > imports.txt
    grep -F libc++ imports.txt
  '';
  installPhase = ''
    mkdir -p "$out"
    cp app.exe resource.o imports.txt "$out/"
  '';
}
