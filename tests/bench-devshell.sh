#!/usr/bin/env bash
# Run from any directory. Pass hyperfine options such as --export-json before.json.
set -euo pipefail
cd "$(dirname "$0")/.."

# Warm each shell before timing so downloads and initial builds are excluded.
exec nix shell nixpkgs#hyperfine -c hyperfine --warmup 2 --runs 10 \
  "$@" \
  'nix develop .#bench-small -c true' \
  'nix develop .#bench-large -c true' \
  'nix develop --no-eval-cache .#bench-small -c true' \
  'nix develop --no-eval-cache .#bench-large -c true'
