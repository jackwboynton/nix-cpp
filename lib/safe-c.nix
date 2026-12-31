{ pkgs }:
let
  inherit (pkgs) lib stdenv;
  version = "0.5.14";
  sources = {
    aarch64-darwin = {
      platform = "macos-arm64";
      hash = "sha256-oDzjtp1LJgDBCA7R+zSx++GwqTj3z+O2WcFzQEkCIXk=";
    };
    x86_64-linux = {
      platform = "linux-x86_64";
      hash = "sha256-QxZWM3i4hrPXm5wSIaK2Wl1pbEA2+uXvjGbkEOYA/Sg=";
    };
  };
  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "nix-cpp: Safe C++ requires aarch64-darwin or x86_64-linux");
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "safe-c";
  inherit version;
  src = pkgs.fetchurl {
    url = "https://github.com/safe-c-project/safe-c/releases/download/safe-c-v${version}/safe-c-${source.platform}.tar.gz";
    inherit (source) hash;
  };

  nativeBuildInputs =
    lib.optionals stdenv.hostPlatform.isLinux [ pkgs.autoPatchelfHook ]
    ++ lib.optionals stdenv.hostPlatform.isDarwin [
      pkgs.cctools
      pkgs.darwin.autoSignDarwinBinariesHook
    ];
  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    stdenv.cc.cc.lib
    pkgs.zlib
    pkgs.zstd
    pkgs.ncurses
  ];
  dontStrip = true;
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -R . "$out/"
    runHook postInstall
  '';

  postInstall = lib.optionalString stdenv.hostPlatform.isDarwin ''
    # Keep the replacement within the space reserved by the Mach-O load command.
    mkdir -p "$out/lib"
    ln -s ${lib.getLib pkgs.zstd}/lib/libzstd.1.dylib "$out/lib/libzstd.1.dylib"
    for tool in "$out/bin/"{clang,clangd,clang-scan-deps}; do
      install_name_tool -change /opt/homebrew/opt/zstd/lib/libzstd.1.dylib \
        @loader_path/../lib/libzstd.1.dylib "$tool"

      # The macOS CI runner has Homebrew, which can hide missing dependencies.
      deps=$(otool -L "$tool")
      if [[ "$deps" == */opt/homebrew/* ]]; then
        echo "$deps" >&2
        exit 1
      fi
    done
  '';
}
