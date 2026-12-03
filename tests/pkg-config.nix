{ pkgs, cpp }:
let
  sharedSuffix = pkgs.stdenv.hostPlatform.extensions.sharedLibrary;
  vendor = pkgs.stdenv.mkDerivation {
    name = "pkg-config-components";
    dontUnpack = true;
    buildPhase = ''
      echo 'int leaf() { return 7; }' > leaf.cpp
      echo 'int leaf(); int selected() { return leaf(); }' > selected.cpp
      $CXX -c selected.cpp
      $AR rcs libselected.a selected.o
      $CXX ${
        if pkgs.stdenv.hostPlatform.isDarwin then
          "-dynamiclib -install_name $out/lib/libleaf${sharedSuffix}"
        else
          "-shared -fPIC"
      } leaf.cpp -o libleaf${sharedSuffix}
    '';
    installPhase = ''
      mkdir -p "$out/lib/pkgconfig"
      cp *.a *${sharedSuffix} "$out/lib/"
      cat > "$out/lib/pkgconfig/selected.pc" <<EOF
      Name: selected
      Description: Static root
      Version: 1
      Libs: -L$out/lib -lselected
      Requires.private: leaf >= 1
      Cflags: -DSELECTED_API
      EOF
      cat > "$out/lib/pkgconfig/leaf.pc" <<EOF
      Name: leaf
      Description: Shared boundary
      Version: 1
      Libs: -L$out/lib -lleaf
      Libs.private: -lnot_installed
      Requires.private: not_installed
      Cflags: -DLEAF_PRIVATE
      EOF
    '';
  };
  leaf = cpp.pkgConfig {
    package = vendor;
    module = "leaf";
    linkage = "shared";
    libraryFile = "lib/libleaf${sharedSuffix}";
  };
  selected = cpp.pkgConfig {
    package = vendor;
    module = "selected";
    linkage = "static";
    libraryFile = "lib/libselected.a";
    privateDependencies = [ leaf ];
  };
  project = cpp.project {
    name = "pkg-config-consumer";
    src = ./dependencies;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = [ selected ];
    };
  };
in
pkgs.runCommandCC "check-pkg-config-components"
  {
    nativeBuildInputs = project.devShell.nativeBuildInputs ++ [
      pkgs.python3
      pkgs.pkgconf-unwrapped
      (import ../lib/pkg-config-field.nix { pkgs = pkgs.buildPackages; })
    ];
    buildInputs = project.devShell.buildInputs;
  }
  ''
    ${project}/bin/app
    cp ${./dependencies/main.cpp} main.cpp
    build
    build/bin/app
    compdb
    test -s compile_commands.json
    python ${./pkg-config.py} ${../lib/pkg-config.py} ${vendor}
    touch "$out"
  ''
