#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
bash "$ROOT/scripts/release-verify.sh" --metadata-only "v$(<"$ROOT/VERSION")" >/dev/null
if bash "$ROOT/scripts/release-verify.sh" --metadata-only "v99.99.99" >/dev/null 2>&1; then
  echo "FAIL: mismatched release tag was accepted" >&2
  exit 1
fi
if bash "$ROOT/scripts/release-verify.sh" --metadata-only "latest" >/dev/null 2>&1; then
  echo "FAIL: non-semver release tag was accepted" >&2
  exit 1
fi
workflow="$ROOT/.github/workflows/release.yml"
docs="$ROOT/docs/RELEASING.md"
grep -Fq 'tags:' "$workflow" || { echo "FAIL: release workflow is not tag-triggered" >&2; exit 1; }
grep -Fq 'id-token: write' "$workflow" || { echo "FAIL: release workflow lacks OIDC permission" >&2; exit 1; }
grep -Fq 'npm publish' "$workflow" || { echo "FAIL: release workflow does not publish npm package" >&2; exit 1; }
grep -Fq -- '--provenance' "$workflow" || { echo "FAIL: release workflow does not request provenance" >&2; exit 1; }
grep -Fq 'SHA256SUMS' "$workflow" || { echo "FAIL: release workflow does not create checksums" >&2; exit 1; }
grep -Fq 'npm-production' "$workflow" || { echo "FAIL: release workflow is missing the protected publishing environment" >&2; exit 1; }
if grep -Eq 'NPM_TOKEN|secrets\.[A-Z_]*NPM' "$workflow"; then echo "FAIL: release workflow references a long-lived npm token" >&2; exit 1; fi
if grep -Eq 'uses: actions/(checkout|setup-node)@v[0-9]+' "$workflow"; then echo "FAIL: release workflow contains a mutable action version tag" >&2; exit 1; fi
grep -Fq 'DOCKER_WATCHDOG_REF' "$docs" || { echo "FAIL: immutable installer ref guidance is missing" >&2; exit 1; }
grep -Fq 'archive/$REF.tar.gz' "$ROOT/install.sh" || { echo "FAIL: installer does not support immutable archive refs" >&2; exit 1; }
printf 'PASS: release tag, metadata, OIDC, provenance, checksum and immutable-source checks\n'
