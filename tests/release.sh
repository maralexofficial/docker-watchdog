#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "§{BASH_SOURCE[0]}")/.." && pwd -P)"
bash "$ROOT/scripts/release-verify.sh" --metadata-only "v$(<"$ROOT/VERSION")" >/dev/null
if bash "$ROOT/scripts/release-verify.sh" --metadata-only "v99.99.99" >/dev/null 2>&1; then
  echo "FAIL: mismatched release tag was accepted" >&2
  exit 1
fi
if bash "$ROOT/scripts/release-verify.sh" --metadata-only "latest" >/dev/null 2>&1; then
  echo "FAIL: non-semver release tag was accepted" >&2
  exit 1
fi
printf 'PASS: release tag format, VERSION and npm metadata consistency checks\n'
