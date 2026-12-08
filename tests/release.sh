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
grep -Fq 'workflow_dispatch:' "$workflow" || { echo "FAIL: release workflow cannot resume an existing immutable tag" >&2; exit 1; }
grep -Fq 'release_tag:' "$workflow" || { echo "FAIL: manual release tag input is missing" >&2; exit 1; }
grep -Fq 'id-token: write' "$workflow" || { echo "FAIL: release workflow lacks OIDC permission" >&2; exit 1; }
grep -Fq 'npm stage publish' "$workflow" || { echo "FAIL: release workflow does not use staged npm publishing" >&2; exit 1; }
grep -Fq 'npm view "${package_name}@${package_version}" version' "$workflow" || { echo "FAIL: release workflow does not skip staging an already published version" >&2; exit 1; }
grep -Fq 'gh release view "$RELEASE_TAG"' "$workflow" || { echo "FAIL: release workflow does not detect an existing GitHub release" >&2; exit 1; }
grep -Fq 'gh release upload "$RELEASE_TAG" "${assets[@]}" --clobber' "$workflow" || { echo "FAIL: release workflow does not update assets on an existing release" >&2; exit 1; }
if grep -Fq 'npm publish' "$workflow"; then echo "FAIL: direct npm publishing is forbidden in the release workflow" >&2; exit 1; fi
grep -Fq 'npm@11.21.3' "$workflow" || { echo "FAIL: staged-publishing npm CLI version is not pinned" >&2; exit 1; }
grep -Fq 'SHA256SUMS' "$workflow" || { echo "FAIL: release workflow does not create checksums" >&2; exit 1; }
grep -Fq 'npm-production' "$workflow" || { echo "FAIL: release workflow is missing the protected publishing environment" >&2; exit 1; }
grep -Fq 'STAGED' "$workflow" || { echo "FAIL: GitHub release does not disclose pending npm approval" >&2; exit 1; }
grep -Fq 'shellcheck --severity=warning' "$workflow" || { echo "FAIL: release workflow omits ShellCheck" >&2; exit 1; }
grep -Fq 'bash tests/container-image.sh' "$workflow" || { echo "FAIL: release workflow omits container image validation" >&2; exit 1; }
grep -Fq 'bash tests/run.sh' "$workflow" || { echo "FAIL: release workflow omits the full regression suite" >&2; exit 1; }
grep -Fq 'npm install --prefix "$install_root"' "$workflow" || { echo "FAIL: release workflow omits packed npm installation validation" >&2; exit 1; }
grep -Fq 'sudo env \\' "$workflow" || { echo "FAIL: packed npm install test does not run privileged postinstall in isolation" >&2; exit 1; }
grep -Fq 'DOCKER_WATCHDOG_TEST_INSTALL=true' "$workflow" || { echo "FAIL: packed npm install test does not enable isolated installer mode" >&2; exit 1; }
grep -Fq 'DOCKER_WATCHDOG_INSTALL_DIR="$test_system/docker-watchdog"' "$workflow" || { echo "FAIL: packed npm install test does not redirect the system install path" >&2; exit 1; }
grep -Fq 'PASS: packed npm archive runs the full isolated system installer' "$workflow" || { echo "FAIL: packed npm install test lacks its successful completion check" >&2; exit 1; }
grep -Fq 'Release npm archive manifest validated' "$workflow" || { echo "FAIL: release workflow omits npm archive manifest validation" >&2; exit 1; }
grep -Fq 'generated Python bytecode' "$workflow" || { echo "FAIL: release workflow does not reject generated Python bytecode" >&2; exit 1; }
grep -Fq 'docs/RELEASING.md' "$workflow" || { echo "FAIL: release workflow does not require packaged release documentation" >&2; exit 1; }
if grep -Eq 'NPM_TOKEN|secrets\.[A-Z_]*NPM' "$workflow"; then echo "FAIL: release workflow references a long-lived npm token" >&2; exit 1; fi
if grep -Eq 'uses: actions/(checkout|setup-node)@v[0-9]+' "$workflow"; then echo "FAIL: release workflow contains a mutable action version tag" >&2; exit 1; fi
grep -Fq 'DOCKER_WATCHDOG_REF' "$docs" || { echo "FAIL: immutable installer ref guidance is missing" >&2; exit 1; }
grep -Fq 'Staged Packages tab' "$docs" && grep -Fq 'Approve the stage with' "$docs" || { echo "FAIL: staged npm approval instructions are missing" >&2; exit 1; }
grep -Fq 'archive/$REF.tar.gz' "$ROOT/install.sh" || { echo "FAIL: installer does not support immutable archive refs" >&2; exit 1; }
printf 'PASS: release tag, metadata, OIDC staged publishing, checksums, quality gates and immutable-source checks\n'
