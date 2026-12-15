{ pkgs, cpp }:
let
  inherit (pkgs) lib;
  llvm = pkgs.llvmPackages_23;
  # Preserve Darwin's Mach-O linker; llvm.bintools selects ELF LLD.
  base =
    if llvm.stdenv.hostPlatform.isDarwin then
      llvm.stdenv
    else
      pkgs.overrideCC llvm.stdenv (llvm.stdenv.cc.override { bintools = llvm.bintools; });
  configured = pkgs.stdenvAdapters.addAttrsToDerivation {
    NIX_CPP_TOOLCHAIN_MARKER = "supplied";
    dontStrip = true;
  } base;
  # A supplied toolchain must not be reconstructed behind the caller's back.
  supplied = configured // {
    override = _: throw "nix-cpp replaced the supplied stdenv";
    cc = configured.cc // {
      override = _: throw "nix-cpp replaced the supplied compiler tools";
    };
  };
  archiver = pkgs.writeShellScript "custom-archiver" ''
    set -eu
    test "$NIX_CPP_TOOLCHAIN_MARKER" = supplied
    ${llvm.llvm}/bin/llvm-ar "$@"
    touch "$2.used-custom-archiver"
  '';
  optimized = cpp.project {
    name = "custom-toolchain-lto";
    stdenv = supplied;
    optimization = 3;
    lto = true;
    toolchain = {
      bintools = null;
      ltoFlags = [ "-flto=full" ];
      archiveTool = archiver;
    };
    src = ./custom-toolchain;
    targets = rec {
      answer = cpp.library {
        name = "answer";
        sources = [ "answer.cpp" ];
      };
      app = cpp.executable {
        name = "app";
        sources = [ "main.cpp" ];
        private.dependencies = [ answer ];
      };
    };
  };
  plain = optimized.override {
    name = "custom-toolchain-plain";
    optimization = 0;
    lto = false;
  };
  defaults = (import ../lib/toolchain.nix { inherit pkgs; }) { };
  gcFlag = if base.hostPlatform.isDarwin then "-Wl,-dead_strip" else "-Wl,--gc-sections";
  hasGC = project: lib.hasInfix gcFlag (builtins.readFile project.ninjaFile);
in
assert defaults.compileFlags == [ "-O2" ] ++ lib.optionals base.hostPlatform.isLinux [
  "-ffunction-sections"
  "-fdata-sections"
];
assert defaults.linkFlags == [ "-O2" gcFlag ];
assert hasGC optimized;
assert !(hasGC plain);
assert hasGC (plain.override { deadCodeElimination = true; });
assert !(hasGC (optimized.override { deadCodeElimination = false; }));
assert defaults.stdenv.cc.drvPath == pkgs.stdenv.cc.drvPath;
assert optimized.devShell.NIX_CPP_TOOLCHAIN_MARKER == "supplied";
assert lib.hasInfix "-flto=full" (builtins.readFile optimized.ninjaFile);
assert !(lib.hasInfix "-flto" (builtins.readFile plain.ninjaFile));
assert lib.hasInfix "-O0" (builtins.readFile plain.ninjaFile);
pkgs.runCommand "check-custom-toolchain" { } ''
  ${optimized}/bin/app
  ${plain}/bin/app
  test -f ${optimized}/lib/libanswer.a.used-custom-archiver
  test -f ${plain}/lib/libanswer.a.used-custom-archiver
  ${llvm.llvm}/bin/llvm-ar p ${optimized}/lib/libanswer.a 0.o > optimized.o
  ${llvm.llvm}/bin/llvm-ar p ${plain}/lib/libanswer.a 0.o > plain.o
  ${llvm.llvm}/bin/llvm-bcanalyzer optimized.o > /dev/null
  if ${llvm.llvm}/bin/llvm-bcanalyzer plain.o > /dev/null 2>&1; then
    echo "disabled LTO still produced LLVM bitcode" >&2
    exit 1
  fi
  grep -q -- -flto=full ${optimized.compdb}/compile_commands.json
  if grep -q -- -flto ${plain.compdb}/compile_commands.json; then
    echo "disabled LTO was still emitted in the compilation database" >&2
    exit 1
  fi
  touch "$out"
''
