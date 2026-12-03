{ pkgs, cpp }:
let
  vendor =
    name: code: dependencies: requires:
    pkgs.stdenv.mkDerivation {
      name = "${name}-1";
      dontUnpack = true;
      propagatedBuildInputs = dependencies;
      buildPhase = ''
        echo '${code}' > library.cpp
        $CXX -c library.cpp
        $AR rcs lib${name}.a library.o
      '';
      installPhase = ''
        mkdir -p "$out/lib/pkgconfig"
        cp lib${name}.a "$out/lib/"
        cat > "$out/lib/pkgconfig/${name}.pc" <<EOF
        Name: ${name}
        Description: Static metadata fixture
        Version: 1
        Requires.private: ${requires}
        Libs: -L$out/lib -l${name}
        Cflags.private: -D${pkgs.lib.toUpper name}_STATIC
        EOF
      '';
    };
  leaf = vendor "pkgstatic_leaf" "int leaf() { return 42; }" [ ] "";
  middle = vendor "pkgstatic_middle" "int leaf(); int middle() { return leaf(); }" [
    leaf
  ] "pkgstatic_leaf";
  root = vendor "pkgstatic_root" "int middle(); int selected() { return middle(); }" [
    middle
  ] "pkgstatic_middle";
  src = ./pkg-config-static;
  project = cpp.project {
    name = "pkg-config-static-consumer";
    inherit src;
    pkgConfigStatic = true;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = [ root ];
      pkgConfig = [ "pkgstatic_root" ];
    };
  };
in
pkgs.runCommandCC "check-pkg-config-static"
  {
    nativeBuildInputs = pkgs.lib.filter (
      package: (package.name or "") != "iwyu"
    ) project.devShell.nativeBuildInputs;
    buildInputs = project.devShell.buildInputs;
  }
  ''
    ${project}/bin/app
    cp ${src}/main.cpp main.cpp
    build
    build/bin/app
    compdb
    test -s compile_commands.json
    case "$(cat build/deps/app.libs.rsp)" in
      *-lpkgstatic_root*-lpkgstatic_middle*-lpkgstatic_leaf*) ;;
      *) echo "Incorrect transitive static archive order" >&2; exit 1 ;;
    esac
    touch "$out"
  ''
