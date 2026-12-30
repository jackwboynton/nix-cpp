{ pkgs, cpp }:
let
  # A sandboxed check cannot invoke Nix. Substitute only the build command
  # and run the real tool from the same expression as the dev shell.
  tool = import ../lib/iwyu.nix {
    nixpkgs = pkgs.path;
    system = pkgs.stdenv.buildPlatform.system;
  };
  nix = pkgs.writeShellScriptBin "nix" ''
    set -eu
    touch nix-called
    test "$1" = build
    test "$5" = "${../lib/iwyu.nix}"
    echo "${tool}"
  '';
  source = pkgs.writeTextDir "main.cpp" ''
    #include <vector>
    #include <zlib.h>
    int main() { return zlibVersion() == nullptr; }
  '';
  project = cpp.project {
    name = "iwyu-check";
    src = source;
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      private.dependencies = [ pkgs.zlib ];
      pkgConfig = [ "zlib" ];
    };
  };
in
pkgs.runCommandCC "check-iwyu"
  {
    nativeBuildInputs = project.devShell.nativeBuildInputs ++ [ nix ];
  }
  ''
    cp ${source}/main.cpp .
    if iwyu > missing.log 2>&1; then
      echo "iwyu unexpectedly succeeded without a compilation database" >&2
      exit 1
    fi
    grep -q 'Run compdb' missing.log
    test ! -e nix-called

    compdb
    test -s build/deps/app.cflags.rsp
    test ! -e build/obj/app/0.o
    test -s ${project.compdb}/main.cpp
    test ! -e ${project.compdb}/build/obj/app/0.o
    grep -F '"directory": "${project.compdb}"' ${project.compdb}/compile_commands.json
    for database in compile_commands.json ${project.compdb}/compile_commands.json; do
      grep -F -- "$(<build/deps/app.cflags.rsp)" "$database"
      if grep -Fq '@build/deps/app.cflags.rsp' "$database"; then
        exit 1
      fi
    done
    if iwyu main.cpp -- -Xiwyu --error=1 > report.log 2>&1; then
      echo "iwyu failed to report the unused include" >&2
      exit 1
    fi
    test -e nix-called
    cat report.log
    grep -q 'main.cpp should remove these lines:' report.log
    grep -q '^- #include <vector>' report.log
    if grep -q 'error:' report.log; then
      cat report.log >&2
      exit 1
    fi
    cmp main.cpp ${source}/main.cpp
    touch "$out"
  ''
