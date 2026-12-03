{ pkgs, cpp }:
let
  project = cpp.project {
    name = "link-outputs";
    src = ../examples/hello;
    cxxFlags = "-std=c++23";
    postBuild = ''touch "$out/staged-assets"'';
    targets.app = cpp.executable {
      name = "app";
      sources = [ "main.cpp" ];
      outputName = "application.bin";
      linkOutputs = [ "application.map" ];
      linkFlags = [
        (
          if pkgs.stdenv.hostPlatform.isDarwin then
            "-Wl,-map,build/bin/application.map"
          else
            "-Wl,-Map,build/bin/application.map"
        )
      ];
    };
  };
  valid =
    outputs:
    (builtins.tryEval ((project.override { targets.app.linkOutputs = outputs; }).ninjaFile.drvPath))
    .success;
in
assert !(valid [ "application.bin" ]);
assert !(valid [ "../escape.map" ]);
pkgs.runCommandCC "check-link-outputs"
  {
    nativeBuildInputs = project.devShell.nativeBuildInputs;
  }
  ''
    test "$(${project}/bin/application.bin)" = "Hello from nix-cpp!"
    test -s ${project}/bin/application.map
    test -f ${project}/staged-assets
    test -f ${project.override { version = "0.2.0"; }}/staged-assets
    cp ${../examples/hello/main.cpp} main.cpp
    run app > first.log
    grep -q 'Hello from nix-cpp!' first.log
    test -s build/bin/application.map
    rm build/bin/application.map
    build app > rebuild.log
    grep -q LINK rebuild.log
    test -s build/bin/application.map
    touch "$out"
  ''
