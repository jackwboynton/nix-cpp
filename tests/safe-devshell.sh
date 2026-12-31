set -euo pipefail

safec++ --version
compdb
grep -F '/bin/clang++ -fsafe-cxx ' compile_commands.json
grep -F -- '-std=c++23' compile_commands.json
test "$CXX_LSP" -ef "$(command -v clangd)"
if ! "$CXX_LSP" --check=main.cpp --compile-commands-dir=. >clangd.log 2>&1; then
  cat clangd.log
  exit 1
fi
grep -F -- '-fsafe-cxx' clangd.log

build hello
grep -Fx "cxx = $(command -v "$CXX")" build.ninja
test "$(./build/bin/hello)" = "Hello from nix-cpp!"
