# Release and supply-chain process

A release is normally started by pushing a version tag. An existing immutable tag can also be processed through the manual workflow dispatch; this is used to safely resume a release after a failed workflow without moving or recreating its tag.

## Release prerequisites

1. Complete the approved project roadmap and update VERSION, package.json and CHANGELOG.md together in the final release phase.
2. Ensure main CI is green for the exact commit to be released.
3. Configure npm Trusted Publishing for @maralexofficial/docker-watchdog:
   - Provider: GitHub Actions
   - Owner: maralexofficial
   - Repository: docker-watchdog
   - Workflow filename: release.yml (npm expects the filename only, not the directory path)
   - Environment: npm-production
   - Allowed action: npm stage publish only; direct npm publish and npm dist-tag are not enabled.
4. Configure the GitHub environment npm-production with required protection/reviewer rules before enabling production publishing.
5. Configure these GitHub Actions repository secrets for Docker Hub publishing:
   - `DOCKERHUB_USERNAME`: Docker Hub account with write access to `maralexofficial/docker-watchdog` (currently `pixel`).
   - `DOCKERHUB_TOKEN`: a Docker Hub Personal Access Token with Read & Write permissions. Never store this token in the repository or workflow source.
6. Protect version tags (v*) with a repository ruleset: restrict creation to authorized maintainers and prohibit tag updates/deletion.

No long-lived npm token is stored in GitHub Secrets. The release job requests a short-lived OIDC identity and stages the npm package. Staged publishing requires npm CLI 11.15.0 or newer and Node.js 22.14.0 or newer. The npm trusted-publisher configuration must match the workflow filename and environment exactly.

## Release trigger and validation

The workflow supports two triggers:

- A pushed tag matching v*.
- A manual workflow dispatch from main with the exact existing tag supplied as release_tag. This path checks out the tag itself, not the current main branch, so the released source remains immutable.

Before staging, the workflow:

- Verifies strict vMAJOR.MINOR.PATCH syntax.
- Requires the tag version to match VERSION and package.json.
- Requires the tag to point to the checked-out commit.
- Checks required runtime, installer, license and changelog files.
- Runs the complete Bash, Docker/Watchtower mock, SMTP, installer, npm migration and CLI regression suite.
- Builds and validates the container image, then publishes `maralexofficial/docker-watchdog:VERSION` and `maralexofficial/docker-watchdog:latest` to Docker Hub for `linux/amd64`. The Docker Hub push occurs only after the container and full regression suites pass.
- Builds the npm package and a source archive from the tagged commit.
- Generates SHA256SUMS for both artifacts.
- Runs npm stage publish using the GitHub Actions OIDC identity when the exact package version is not already publicly available. If that version is already published, staging is skipped on a retry.
- Creates the GitHub Release if it does not exist. If it already exists, the workflow reuses it and uploads or replaces the source archive, npm archive and checksum manifest without overwriting the release title or notes.

When a new version is staged, it is not publicly installable until a maintainer reviews and approves it with 2FA. A retry after publication detects the already-public version and skips staging. A successful GitHub Actions run can therefore mean either "staged" or "already published".

The workflow uses full commit SHAs for GitHub Actions dependencies and disables setup-node package-manager caching in the publishing job. It does not update project version files, create tags, or publish anything on a normal push to main.

## Review and approve the npm stage

After the workflow succeeds:

1. Open npmjs.com and navigate to the package's Staged Packages tab.
2. Inspect the staged package name, version, contents and provenance.
3. Approve the stage with the npm account's required 2FA, or reject it if anything is incorrect.

The approval is an explicit maintainer action and is not performed by GitHub Actions. npm stage list/view/approve/reject require interactive authentication; they cannot be performed by the workflow's OIDC identity.

## Verify release artifacts

Download all three GitHub Release assets into the same directory, then run:

    sha256sum -c SHA256SUMS

To inspect npm package signatures after approval, use the npm CLI:

    npm audit signatures @maralexofficial/docker-watchdog@VERSION

Replace VERSION with the released semantic version.

## Reproducible installer source selection

The system installer accepts DOCKER_WATCHDOG_REF as a branch, tag or commit reference. For reproducible deployments, use the full 40-character commit SHA from the GitHub Release rather than the mutable main branch:

    RELEASE_COMMIT="<40-character-commit-sha>"
    curl -fsSL "https://raw.githubusercontent.com/maralexofficial/docker-watchdog/${RELEASE_COMMIT}/install.sh" \
      | sudo DOCKER_WATCHDOG_REF="${RELEASE_COMMIT}" bash

The installer downloads the matching GitHub archive for that same ref. The default main ref remains available for development/testing convenience, but it is not an immutable supply-chain pin.

## Operational safety

- Do not create a release tag before the final release phase is approved.
- Do not publish from a developer workstation using a long-lived npm token.
- Do not overwrite or move an existing version tag.
- Verify SHA256SUMS before distributing downloaded release artifacts.
- Missing Docker Hub credentials or a failed image push stops the workflow before npm staging and GitHub Release creation.
- A failed staging operation stops the workflow before GitHub Release creation.
- A successful staging operation still requires explicit npm approval with 2FA before the package version becomes public.
- Resume a failed release from the same immutable tag using workflow_dispatch; never create or move a second tag for the same version.
