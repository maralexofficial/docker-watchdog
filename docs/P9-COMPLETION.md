# P9 completion report — release-test correction and CI acceptance

**Phase:** P9 — Release-test regression correction  
**Implementation status:** Complete; CI acceptance passed  
**Branch:** `main`  
**Correction commit:** [`0a35b673fb143cac6e50fbf253e247050442f38e`](https://github.com/maralexofficial/docker-watchdog/commit/0a35b673fb143cac6e50fbf253e247050442f38e)  
**CI:** [Run #692](https://github.com/maralexofficial/docker-watchdog/actions/runs/48035863998) — success  
**Application version:** `1.2.0` (unchanged)

## 1. Objective

P9 addressed the faulty regression assertion in `tests/release.sh` that checked whether the release workflow runs the packed npm installation test with elevated privileges in an isolated test environment.

The workflow contains the shell command prefix `sudo env \` (one literal trailing backslash). The test had searched for an incorrectly escaped form containing two backslashes, so the assertion rejected the correct workflow content.

## 2. Change delivered

Only `tests/release.sh` was changed.

| File | Change |
|---|---|
| `tests/release.sh` | Corrected the fixed-string assertion to match the actual `sudo env \` line in `.github/workflows/release.yml`. |

The assertion continues to verify that the packed npm installation is invoked through the privileged, isolated installer path. The workflow implementation itself was not changed in P9.

Commit message: `Fix release test backslash assertion`.

## 3. CI acceptance

The push to `main` triggered GitHub Actions CI run #692 for correction commit `0a35b673fb143cac6e50fbf253e247050442f38e`.

**Result: SUCCESS — one job completed successfully in 54 seconds.**

| CI step | Result |
|---|---|
| Set up job and checkout | Passed |
| Node.js setup | Passed |
| Install ShellCheck | Passed |
| Required project structure | Passed |
| Node.js launcher syntax | Passed |
| Bash syntax | Passed |
| Python broker syntax | Passed |
| Persistence validation and backup/restore | Passed |
| ShellCheck | Passed |
| Smoke and integration tests | Passed |
| Container image build and validation | Passed |
| npm CLI tests | Passed |
| Upload CI diagnostic logs | Passed |
| npm package metadata and contents | Passed |
| Installation from packed npm archive | Passed |
| Job cleanup | Passed |

The packed npm archive test in CI passed, including the isolated privileged postinstall path. This confirms the CI acceptance checks for the package archive and installer behavior exercised by this workflow.

## 4. Version and release boundary

The repository version files were inspected after the correction:

- `VERSION`: `1.2.0`
- `package.json`: `1.2.0`

No version bump was made in P9.

P9 did not:
- create or move a Git tag;
- start the release workflow;
- publish a package to npm;
- push an image to Docker Hub;
- create or modify a GitHub Release;
- deploy or modify a production server.

The successful CI #692 run is the normal `CI` workflow. It is not a successful release workflow and does not mean that any release artifact has been published.

## 5. Release handoff

P9 implementation and CI acceptance are complete. The repository is ready for the separately authorized release workflow step, subject to the release prerequisites in [RELEASING.md](RELEASING.md).

Before starting that workflow, select the intended existing immutable tag and verify that it points to the exact commit intended for release. The release workflow documentation describes the tag trigger and the manual `workflow_dispatch` path for processing an existing tag.

The release workflow has consequential external actions: according to `docs/RELEASING.md`, it builds and pushes the Docker image to Docker Hub after its container and regression checks, stages the npm package using OIDC when that version is not already published, and creates or updates the GitHub Release. npm staging still requires explicit maintainer approval with 2FA before the package becomes public.

## 6. Phase result

**P9 is complete.** The faulty release-test assertion is corrected on `main`, and the complete CI #692 workflow passed.

No release or publication was performed as part of P9.
