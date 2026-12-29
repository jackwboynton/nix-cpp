{ pkgs }:

{
  expandedTargets,
  executables,
  externalPackages,
  ninjaCommand,
  shellNinja,
  compdb,
  exeSuffix,
  stdenv ? pkgs.stdenv,
  pkgConfigTool ? pkgs.buildPackages.pkg-config,
}:

let
  inherit (pkgs) lib;

  iwyu = pkgs.pkgsBuildBuild.include-what-you-use.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      # Nix's C++ header flags use -cxx-isystem, which IWYU's wrapper ignores.
      substituteInPlace $out/bin/include-what-you-use \
        --replace-fail '-isystem)' '-isystem|-cxx-isystem)'
    '';
  });

  runCases = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      key: target:
      "  ${lib.escapeShellArg key}) executable=${lib.escapeShellArg "build/bin/${if (target.outputName or null) != null then target.outputName else "${target.name}${exeSuffix}"}"} ;;"
    ) executables
  );
in
(pkgs.mkShell.override { inherit stdenv; }) {
  packages = [
    shellNinja
    pkgConfigTool

    (pkgs.buildPackages.writeShellScriptBin "build" ''
      exec ${ninjaCommand} "$@"
    '')

    (pkgs.buildPackages.writeShellScriptBin "run" ''
      target="$1"
      shift
      case "$target" in
      ${runCases}
        *) echo "Unknown executable target: $target" >&2; exit 2 ;;
      esac
      ${ninjaCommand} "$target" && exec "$executable" "$@"
    '')

    compdb

    (pkgs.buildPackages.writeShellScriptBin "iwyu" ''
      if [ ! -f compile_commands.json ]; then
        echo "No compile_commands.json found. Run compdb in the project directory first." >&2
        exit 1
      fi
      exec ${iwyu}/bin/iwyu_tool.py -p . "$@"
    '')
  ];
  buildInputs = externalPackages;

  shellHook = ''
    # nix develop can reuse an environment captured with a different core count.
    if nixCppCores=$(nix config show cores 2>/dev/null) && [[ "$nixCppCores" =~ ^[0-9]+$ ]]; then
      if [[ "$nixCppCores" == 0 ]]; then
        nixCppCores=$(${pkgs.buildPackages.coreutils}/bin/nproc)
      fi
      export NIX_BUILD_CORES="$nixCppCores"
    fi
    unset nixCppCores
    complete -W ${lib.escapeShellArg (lib.concatStringsSep " " (lib.attrNames expandedTargets))} run build
  '';
}
