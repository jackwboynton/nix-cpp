{
  pkgs,
  devShell,
  compdb,
  hasModules
}:
let
  safe = import ./safe-c.nix { inherit pkgs; };

  server = if hasModules then import ./safe-clangd.nix { inherit pkgs safe; } else safe;

  # Keep the unwrapped clang and linker off PATH. clangd reads the driver
  # arguments directly, so it needs the flags normally added by safec++.
  clangd = pkgs.writeShellScript "safe-clangd" ''
    # Nix-provided interfaces (including std.cppm) live outside the source
    # tree. Use the project's database for those files too.
    dir="$PWD"
    for arg in "$@"; do
      case "$arg" in
        -compile-commands-dir|--compile-commands-dir|-compile-commands-dir=*|--compile-commands-dir=*) dir=; break ;;
      esac
    done
    while [[ -n "$dir" && "$dir" != / ]]; do
      if [[ -f "$dir/compile_commands.json" ]]; then
        set -- "--compile-commands-dir=$dir" "$@"
        break
      fi
      [[ ! -e "$dir/.git" ]] || break
      dir="''${dir%/*}"
    done
    exec ${server}/bin/clangd --experimental-modules-support --reuse-prebuilt-module-file=false "$@"
  '';
  tools = pkgs.runCommand "safe-cxx-tools" { } ''
    mkdir -p "$out/bin"
    ln -s ${clangd} "$out/bin/clangd"
    ln -s ${safe}/bin/safec++ "$out/bin/safec++"
  '';
  safeCompdb = pkgs.writeShellScriptBin "compdb" ''
    set -eu
    driver="${safe}/bin/clang++ -fsafe-cxx -isystem ${safe}/share/safe-cxx-std"
    ${if pkgs.stdenv.hostPlatform.isDarwin then ''
      # Nix supplies libc++ separately from the Apple SDK. Preserve the
      # wrapper's search order, including any target-specific headers.
      driver+=" -isysroot ''${SDKROOT:?missing Darwin SDK} -nostdinc++"
      search=$("$CXX" -E -x c++ -v - </dev/null 2>&1)
      includes=$(printf '%s\n' "$search" | awk '/^ +\/.*\/c[+][+]\/v1\/?$/ { print $1 }')
      if [ -z "$includes" ]; then
        echo "No libc++ headers found in $CXX search paths" >&2
        printf '%s\n' "$search" >&2
        exit 1
      fi
      while IFS= read -r dir; do
        driver+=" -isystem $dir"
      done <<< "$includes"
    '' else ''
      driver+=" -stdlib=libc++ -idirafter ${pkgs.glibc.dev}/include"
    ''}
    export NIX_CPP_COMPDB_CXX="$driver"
    exec ${compdb}/bin/compdb "$@"
  '';
in
devShell.overrideAttrs (old: {
  CXX_LSP = "${tools}/bin/clangd";
  shellHook = (old.shellHook or "") + ''
    export PATH="${safeCompdb}/bin:${tools}/bin:$PATH"
  '';
})
