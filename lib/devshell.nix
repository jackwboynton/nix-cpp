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
  # Keep a flake's existing store path alive without re-copying nixpkgs.
  source = toString pkgs.path;
  nixpkgs =
    if builtins.dirOf source == builtins.storeDir then
      builtins.appendContext source { ${source}.path = true; }
    else
      "${pkgs.path}";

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
      tool=$(nix build --no-link --print-out-paths --file ${./iwyu.nix} \
        --argstr nixpkgs ${nixpkgs} \
        --argstr system ${pkgs.stdenv.buildPlatform.system}) || exit $?
      exec "$tool/bin/iwyu_tool.py" -p . "$@"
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
