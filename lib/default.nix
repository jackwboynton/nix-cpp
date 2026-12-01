{ pkgs }:

let
  targets = import ./targets.nix {
    inherit (pkgs) lib;
  };

  project = import ./project.nix {
    inherit pkgs;
    targetsLib = targets;
  };
in
targets
// project
// {
  emscriptenStdenv = import ./toolchain-emscripten.nix { inherit pkgs; };
  mingwStdenv = import ./toolchain-mingw.nix { inherit pkgs; };
  pkgConfig = import ./pkg-config.nix {
    inherit pkgs;
    inherit (targets) external;
  };
}
