#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
MODE=release
if [[ "${1:-}" == "--metadata-only" ]]; then MODE=metadata; shift; fi
TAG="${1:-${GITHUB_REF_NAME:-}}"
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Release tag must use vMAJOR.MINOR.PATCH."
VERSION="$(<"$ROOT/VERSION")"
[[ "$TAG" == "v$VERSION" ]] || fail "Release tag $TAG does not match VERSION $VERSION."
command -v node >/dev/null 2>&1 || fail "Node.js is required to verify package metadata."
PACKAGE_VERSION="$(node -p "require('$ROOT/package.json').version")"
[[ "$PACKAGE_VERSION" == "$VERSION" ]] || fail "package.json version $PACKAGE_VERSION does not match VERSION $VERSION."
for required in package.json VERSION CHANGELOG.md LICENSE docker-watchdog install.sh update.sh uninstall.sh .env.example bin/docker-watchdog.js bin/docker-watchdog-uninstall.js bootstrap/bootstrap.sh bootstrap/config.sh src/cli/main.sh; do
  [[ -f "$ROOT/$required" ]] || fail "Release source is missing required file: $required"
done
[[ -x "$ROOT/docker-watchdog" && -x "$ROOT/install.sh" && -x "$ROOT/update.sh" && -x "$ROOT/uninstall.sh" ]] || fail "Release entrypoints must be executable."
if [[ "$MODE" == metadata ]]; then printf 'PASS: release metadata matches %s\n' "$TAG"; exit 0; fi
command -v git >/dev/null 2>&1 || fail "Git is required to verify the release tag."
TAG_COMMIT="$(git -C "$ROOT" rev-parse --verify "${TAG}^{commit}" 2>/dev/null)" || fail "Release tag $TAG is not present in the checkout."
HEAD_COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
[[ "$TAG_COMMIT" == "$HEAD_COMMIT" ]] || fail "Release tag $TAG does not point to the checked-out commit."
[[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]] || fail "Working tree has tracked changes."
printf 'PASS: release tag %s, VERSION %s and package metadata are consistent at %s\n' "$TAG" "$VERSION" "$HEAD_COMMIT"
