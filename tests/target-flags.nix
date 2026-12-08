{ pkgs, cpp }:
let
  inherit (pkgs) lib;
  src = ./target-flags;
  project = cpp.project {
    name = "target-flags";
    inherit src;
    cxxFlags = "-std=c++20 -Wall -Wextra -Werror -DFLAG_VALUE=1";
    targets = rec {
      library = cpp.library {
        name = "library";
        sources = [ "library.cpp" ];
        cxxFlags = "-UFLAG_VALUE -DFLAG_VALUE=2 -DTARGET_LIBRARY -Wno-deprecated-declarations";
        testSources = [ "library-test.cpp" ];
      };
      app = cpp.executable {
        name = "app";
        sources = [ "main.cpp" ];
        cxxFlags = "-DTARGET_APP";
        private.dependencies = [ library ];
        testSources = [ "main.cpp" ];
      };
      plain = cpp.executable {
        name = "plain";
        sources = [ "plain.cpp" ];
      };
    };
  };
  # Inspect language-specific commands without requiring an Objective-C frontend
  # on Linux. Module interfaces are built separately below.
  languages = project.override {
    targets.library.sources = [
      "objc.m"
      "objcxx.mm"
    ];
    targets.library.modules = [
      {
        name = "target.flags";
        source = "interface.cppm";
      }
    ];
  };
  withModule = project.override {
    targets.library.modules = [
      {
        name = "target.flags";
        source = "interface.cppm";
      }
    ];
  };
  changed = project.override { targets.library.cxxFlags = "-DCHANGED"; };
in
assert project.targets.plain.cxxFlags == "";
assert !(project.targetPackages.library.cppUsage ? cxxFlags);
assert project.targetPackages.library.drvPath != changed.targetPackages.library.drvPath;
assert project.targetPackages.plain.drvPath == changed.targetPackages.plain.drvPath;
pkgs.runCommandCC "check-target-flags"
  {
    # Exercise the development build helpers without building the unrelated IWYU tool.
    nativeBuildInputs = lib.filter (p: lib.getName p != "iwyu") project.devShell.nativeBuildInputs ++ [
      pkgs.python3
    ];
  }
  ''
    ${project}/bin/app
    ${project}/bin/plain
    ${project}/bin/library-tests
    ${project}/bin/app-tests
    test -f ${withModule.targetPackages.library}/lib/liblibrary.a
    cp -R ${src}/. .
    build
    build/bin/app
    build/bin/plain
    build/bin/library-tests
    build/bin/app-tests
    compdb
    python3 ${./target-flags/check.py} compile_commands.json ${project.compdb}/compile_commands.json ${languages.compdb}/compile_commands.json
    touch "$out"
  ''
