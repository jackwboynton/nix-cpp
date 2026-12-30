{ nixpkgs, system }:
let
  pkgs = import nixpkgs {
    inherit system;
    config = { };
    overlays = [ ];
  };
in
pkgs.pkgsBuildBuild.include-what-you-use.overrideAttrs (old: {
  postInstall = (old.postInstall or "") + ''
    # Nix's C++ header flags use -cxx-isystem, which IWYU's wrapper ignores.
    substituteInPlace $out/bin/include-what-you-use \
      --replace-fail '-isystem)' '-isystem|-cxx-isystem)'
  '';
})
