{ pkgs }:

{
  base ? pkgs.stdenv,
  llvmPackages ? null,
}:

let
  inherit (pkgs) lib;
  prefix = base.cc.targetPrefix;
  isClang = base.cc.isClang or false;
  compiler = if llvmPackages == null then base.cc.cc else llvmPackages.clang-unwrapped;
  cc = base.cc.override (old: {
    # Keep the base toolchain's libc++, compiler-rt and unwind runtime together.
    cc = compiler;
    # The original resource root combines builtin headers with target runtimes.
    extraBuildCommands = (old.extraBuildCommands or "") + lib.optionalString (llvmPackages != null) ''
      ln -sfn ${lib.getLib compiler}/lib/clang/${lib.versions.major compiler.version}/include "$out/resource-root/include"
    '';
    bintools = (if llvmPackages == null then old.bintools else llvmPackages.bintools).override (bin: {
      extraBuildCommands = (bin.extraBuildCommands or "") + ''
        rm -f "$out/bin/${prefix}windres"
        cat > "$out/bin/${prefix}windres" <<'EOF'
        #!${pkgs.buildPackages.runtimeShell}
        exec ${lib.getBin bin.bintools}/bin/${prefix}windres \
          --preprocessor=${lib.getBin compiler}/bin/clang \
          --preprocessor-arg=-E --preprocessor-arg=-xc --preprocessor-arg=-DRC_INVOKED \
          --preprocessor-arg=--target=${base.hostPlatform.config} \
          -I${lib.getDev old.libc}/include "$@"
        EOF
        chmod +x "$out/bin/${prefix}windres"
      '';
    });
  });
in
assert lib.assertMsg base.hostPlatform.isMinGW "cpp.mingwStdenv requires a MinGW target";
assert lib.assertMsg (llvmPackages == null || isClang)
  "cpp.mingwStdenv: upgrading LLVM requires a Clang base toolchain";
if isClang then pkgs.overrideCC base cc else pkgs.withCFlags [ "-Wa,-mbig-obj" ] base
