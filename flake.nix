{
  description = "Nix-native C++ build definitions";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "aarch64-darwin"
        "x86_64-linux"
      ];
      forAllSystems = lib.genAttrs systems;

      exampleNames = [
        "hello"
        "install"
        "arrow"
        "assets"
        "duckdb"
        "external-dependencies"
        "libraries"
        "modules"
        "link_order"
        "objective_c"
      ];

      examples = lib.genAttrs exampleNames (
        name:
        let
          example = import ./examples/${name}/flake.nix;
          outputs = example.outputs {
            inherit nixpkgs;
            nix-cpp = self;
            self = outputs // {
              outPath = ./examples/${name};
            };
          };
        in
        outputs
      );
    in
    {
      lib.mkCpp = pkgs: import ./lib { inherit pkgs; };

      checks = forAllSystems (
        system:
        lib.foldlAttrs (
          checks: name: example:
          checks
          // lib.mapAttrs' (checkName: check: lib.nameValuePair "${name}-${checkName}" check) (
            example.checks.${system} or { }
          )
        ) { } examples
        // {
          link-outputs = import ./tests/link-outputs.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          pkg-config-components = import ./tests/pkg-config.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          pkg-config-static = import ./tests/pkg-config-static.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          emscripten-toolchain = import ./tests/emscripten-toolchain.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          project-toolchain = import ./tests/toolchain.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          dependencies = import ./tests/dependencies.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
          iwyu = import ./tests/iwyu.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            cpp = self.lib.mkCpp nixpkgs.legacyPackages.${system};
          };
        }
        // lib.optionalAttrs (system == "x86_64-linux") {
          mingw-toolchain = import ./tests/mingw-toolchain.nix {
            pkgs = nixpkgs.legacyPackages.${system};
          };
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);
    };
}
