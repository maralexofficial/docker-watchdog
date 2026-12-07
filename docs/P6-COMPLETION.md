# P6 completion report — broker security regression tests

**Phase:** P6 — Security regression coverage  
**Implementation status:** Complete; CI acceptance passed  
**Branch:** `main`  
**Validated implementation commit:** `cae6e1e051f409646a0fb03c64f662f2f821ed4f`  
**CI:** [Run #555](https://github.com/maralexofficial/docker-watchdog/actions/runs/47902188559) — success  
**Application version:** `0.14.0` (unchanged)

## 1. Objective

P6 strengthens automated security regression coverage around the restricted Docker broker. The tests verify that the broker protocol does not expose additional Docker operations and that a restart request cannot reach a mutating Docker API endpoint unless the live container inspection permits it.

P6 adds test coverage only. It does not broaden the broker's production API or change the Docker runtime architecture.

## 2. Delivered test coverage

The following regression tests were added to `tests/broker.py`:

| Test | Security property verified |
|---|---|
| `test_forbidden_actions_never_reach_docker_api` | Unsupported actions (`exec`, `create`, `delete`, `logs`, `prune`), unexpected request fields, invalid IDs and forced restart requests are rejected without invoking any Docker API operation. |
| `test_allowed_actions_use_only_expected_docker_operations` | The list and inspect protocol actions invoke only their expected read-only Docker operations. |
| `test_restart_requires_live_restart_label_before_api_mutation` | A restart request performs a fresh inspect and is denied when the live restart-label policy does not permit the operation; no mutating API request follows. |

The restart-denial test uses a `DockerAPI` test double with the same constructor contract as the production class. It records the Docker API calls and asserts that the only call is the live inspect request. This prevents a false-positive test that fails before exercising the restart guard.

Existing broker protocol and security regression tests remain part of the test suite, including peer credential authorization, duplicate JSON-key rejection, invalid container ID rejection, Docker endpoint validation, configuration parsing safety, symlink logger protection and broker systemd hardening assertions.

## 3. CI acceptance

The full GitHub Actions workflow completed successfully:

[CI run #555 — success](https://github.com/maralexofficial/docker-watchdog/actions/runs/47902188559)

| CI check | Result |
|---|---|
| Required project structure and executable launchers | Passed |
| Node.js launcher syntax | Passed |
| Bash syntax | Passed |
| Python broker/client syntax | Passed |
| Persistence validation and backup/restore tests | Passed |
| ShellCheck | Passed |
| Smoke and integration test suite, including broker security tests | Passed |
| Container image build and validation | Passed |
| npm package tests | Passed |
| npm metadata and package contents | Passed |
| Installation from packed npm archive | Passed |

The successful run used implementation commit `cae6e1e051f409646a0fb03c64f662f2f821ed4f`. All 20 reported job steps completed successfully.

## 4. Scope and limitations

- These are automated regression tests using controlled test doubles; they are not a penetration test or an independent security certification.
- The restart-denial test proves that the broker does not issue the mutating Docker API call when the live policy denies restart. It does not perform a real restart of a production or disposable container.
- No production Docker container, image, volume, daemon configuration or Watchdog service was changed as part of P6.
- No production server deployment was performed.

## 5. Release and version boundary

- Application version remains `0.14.0`.
- No version bump was made.
- No release tag was created.
- No GitHub release, npm publication or container registry publication was performed.

## 6. Phase result

**P6 implementation and CI acceptance are complete.** The broker security regression tests are committed to `main`, and the complete CI workflow passed.

The next phase or release action requires its own explicit approval. P6 completion does not authorize a version change, release, npm publication or production deployment.
