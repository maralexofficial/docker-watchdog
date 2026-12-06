# Release and supply-chain process

A release is created only by pushing a version tag. The release workflow does not run from ordinary branch pushes or manual dispatch.

## Release prerequisites

1. Complete the approved project roadmap and update VERSION, package.json and CHANGELOG.md together in the final release phase.
2. Ensure main CI is green for the exact commit to be released.
3. Configure npm Trusted Publishing for @maralexofficial/docker-watchdog:
   - Provider: GitHub Actions
   - Owner: maralexofficial
   - Repository: docker-watchdog
   - Workflow filename: release.yml (npm expects the filename only, not the directory path)
   - Environment: npm-production
4. Configure the GitHub environment npm-production with required protection/reviewer rules before enabling production publishing.
5. Protect version tags (v*) with a repository ruleset: restrict creation to authorized maintainers and prohibit tag updates/deletion.

No long-lived npm token is stored in GitHub Secrets. The release job requests a short-lived OIDC identity and publishes with npm provenance. The npm trusted-publisher configuration must match the workflow filename and environment exactly. A newly configured publisher must complete its first successful publish within two days or the configuration expires.

## Release trigger and validation

The only release trigger is a pushed tag matching v*. Before publishing, the workflow:

- Verifies strict vMAJOR.MINOR.PATCH syntax.
- Requires the tag version to match VERSION and package.json.
- Requires the tag to point to the checked-out commit.
- Checks required runtime, installer, license and changelog files.
- Runs the complete Bash, Docker/Watchtower mock, SMTP, installer, npm migration and CLI regression suite.
- Builds the npm package and a source archive from the tagged commit.
- Generates SHA256SUMS for both artifacts.
- Publishes the npm archive with provenance, then creates the GitHub Release and attaches both archives and the checksum manifest.

The workflow uses full commit SHAs for GitHub Actions dependencies and disables setup-node package-manager caching in the publishing job. It does not update project version files, create tags, or publish anything on a normal push to main.

## Verify release artifacts

Download all three GitHub Release assets into the same directory, then run:

    sha256sum -c SHA256SUMS

To inspect npm package signatures after publication, use the npm CLI:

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
- A failed npm publish stops the workflow before GitHub Release creation; a failed GitHub Release creation leaves the npm version published. Recovery must resume from the same immutable tag and must never republish a version already present on npm.
