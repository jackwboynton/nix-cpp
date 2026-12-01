{ pkgs }:
pkgs.stdenv.mkDerivation {
  name = "cpp-pkg-config-field";
  dontUnpack = true;
  nativeBuildInputs = [ pkgs.pkg-config ];
  buildInputs = [ pkgs.pkgconf-unwrapped ];
  buildPhase = ''
    $CC -Wall -Wextra -Werror ${./pkg-config-field.c} $(pkg-config --cflags --libs libpkgconf) -o cpp-pkg-config-field
  '';
  installPhase = ''
    mkdir -p "$out/bin"
    cp cpp-pkg-config-field "$out/bin/"
  '';
}
