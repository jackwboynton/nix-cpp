{ pkgs }:

{
  base ? pkgs.stdenv,
  optimization ? 2,
  deadCodeElimination ? optimization != 0 && optimization != 1,
  lto ? false,
  ltoFlags ?
    if base.cc.isClang or false then
      [ "-flto=thin" ]
    else if base.cc.isGNU or false then
      [ "-flto" ]
    else
      throw "nix-cpp: LTO is unsupported for this compiler",
  bintools ?
    if lto && (base.cc.isClang or false) && !base.hostPlatform.isDarwin then
      base.cc.cc.llvmPackages.bintools
    else
      null,
  archiveTool ?
    if lto && (base.cc.isGNU or false) then
      "gcc-ar"
    else if lto && (base.cc.isClang or false) && base.hostPlatform.isDarwin then
      "llvm-ar"
    else
      "ar",
}:

let
  cc = base.cc;

  isClang = cc.isClang or false;
  isGcc = cc.isGNU or false;

  optimizationFlag =
    if
      builtins.elem optimization [
        0
        1
        2
        3
        "s"
        "z"
      ]
    then
      "-O${toString optimization}"
    else
      throw "nix-cpp: invalid optimization level";

  inherit (base) hostPlatform;
  splitSections = deadCodeElimination && (hostPlatform.isLinux || hostPlatform.isMinGW);
  commonFlags = [ optimizationFlag ] ++ pkgs.lib.optionals lto ltoFlags;

  stdenv =
    if bintools == null then base else pkgs.overrideCC base (cc.override { inherit bintools; });
in
{
  inherit stdenv archiveTool;
  moduleExtension =
    if isGcc then
      "gcm"
    else if isClang then
      "pcm"
    else
      throw "cpp.project: named C++ modules require GCC or Clang";

  compileFlags = commonFlags ++ pkgs.lib.optionals splitSections [
    "-ffunction-sections"
    "-fdata-sections"
  ];
  linkFlags =
    commonFlags
    ++ pkgs.lib.optional splitSections "-Wl,--gc-sections"
    ++ pkgs.lib.optional (deadCodeElimination && hostPlatform.isDarwin) "-Wl,-dead_strip";

  # GCC's wrappers load the compiler's LTO plugin when handling archives.
  ranlibTool = if lto && isGcc then "gcc-ranlib" else "ranlib";

  languageDefaults = {
    cxxFlags = "";
    objcFlags = "-fobjc-arc";
    objcxxFlags = "-fobjc-arc";
  };
}
