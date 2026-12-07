> **Historical audit notice:** This audit predates the current P1/P2 broker and configuration changes. Do not treat its findings as a statement of the current repository state. For the current security review, read [SECURITY-GATE.md](SECURITY-GATE.md). Revalidate every finding against the current `main` branch before acting on it.

# Repository Audit — Docker Watchdog

**Audit date:** 2026-12-06  
**Repository:** `maralexofficial/docker-watchdog`  
**Branch:** `main`  
**Audited revision:** `59c6d82623e59644b272ba9307b1169339ef088f`  
**Package version in repository:** `0.13.1`  
**Audit type:** Static repository, architecture, security, test, CI/CD and documentation review

---

## 1. Executive summary

The repository has a useful separation of concerns at the directory level, a functioning CI pipeline and a meaningful automated test suite. Configuration defaults, npm project-root isolation, restrictive permissions for the generated `.env`, atomic state-file replacement, process locking and bounded recovery attempts are positive controls.

The implementation is not yet consistently modular internally: the complete monitoring workflow remains in `src/legacy/check.sh`, which is sourced by the nominal application layer. There are also security and operational issues that should be addressed before expanding the feature set.

### Overall assessment

| Area | Assessment | Main observation |
|---|---|---|
| Security | Needs improvement | Credentials passed in curl arguments; executable configuration; destructive path handling |
| Architecture | Needs improvement | Legacy monitoring implementation is still the active application |
| Structure | Good foundation | Clear top-level separation, but some modules are only wrappers |
| File responsibilities and size | Mixed | Several files combine multiple responsibilities; largest runtime files deserve decomposition |
| Error handling | Generally good | Explicit error helpers and traps; some best-effort paths can obscure partial failures |
| State and persistence | Functional, needs hardening | Atomic state writes; directory permissions and key mapping need review |
| Docker integration | Functional design, limited verification | Adapter is mocked in tests; no live daemon integration test |
| Watchtower integration | Useful but trust-sensitive | Shared writable marker storage is a cross-container trust boundary |
| Notifications | Functional design, security gap | ntfy and SMTP credentials can appear in process arguments |
| Reporting | Good foundation | Historical event journals and cross-day duration accounting are tested |
| Tests | Good baseline, incomplete coverage | Strong shell-level tests; SMTP and full lifecycle behavior need dedicated tests |
| CI/CD | Good baseline | ShellCheck and npm packaging checks; action references are not SHA-pinned |
| Documentation | Broad coverage | One Watchtower label typo and some operational/security details need correction |

**No implementation changes were made as part of this audit.** This document records findings and recommendations; remediation should be handled as a separate, prioritized workstream.

---

## 2. Scope and method

The audit reviewed the tracked repository at the revision above, including:

- Bash entrypoints, bootstrap and configuration loading
- Core modules, monitoring/recovery workflow and state persistence
- Docker, Watchtower, ntfy and SMTP integrations
- Node.js npm launchers and uninstall logic
- System installer and uninstaller
- Test scripts and GitHub Actions workflow
- npm package metadata and file allowlist
- README, configuration and feature documentation
- Repository metadata and available branch/ruleset information

The review was static. It did not execute the watchdog against a production Docker daemon, inspect the user's server filesystem, perform a penetration test, or verify real SMTP/ntfy credentials. Findings are based on code paths visible in the audited revision.

### CI status at audit time

The latest check run associated with the audited commit completed successfully:

- Workflow: **Bash quality and smoke tests**
- Run: [GitHub Actions run 47668122600](https://github.com/maralexofficial/docker-watchdog/actions/runs/47668122600)
- Result: **success**

A green CI run confirms the checks currently defined by the project; it does not establish that every security property or runtime scenario is covered.

Repository rulesets endpoint returned an empty list. Branch-protection details could not be read with the available GitHub permission, so branch protection is **not verified** and is not classified as absent.

---

## 3. Findings by priority

Severity meanings:

- **High:** Security or data-loss exposure that should be resolved before further feature expansion.
- **Medium:** Material reliability, maintainability or defense-in-depth issue.
- **Low:** Documentation, supply-chain hardening or quality improvement.

### AUD-001 — High: Notification credentials are passed in process arguments

**Files:**
- `src/integrations/ntfy/transport.sh` — `watchdog_ntfy_publish()`
- `src/integrations/smtp/transport.sh` — `watchdog_smtp_publish()`

The ntfy transport adds the bearer token as an argument to curl's `-H` option. SMTP authentication is passed through curl's `--user` argument. Depending on host process visibility and permissions, command-line arguments can be inspected through process listings or `/proc`.

This creates avoidable exposure of:
- `NTFY_TOKEN`
- `SMTP_USERNAME`
- `SMTP_PASSWORD`

**Recommendation:**
Use a protected curl configuration source (for example, a short-lived file or file descriptor with restrictive permissions) rather than placing credentials in curl's argument vector. Ensure temporary credential material is removed on success, failure and signal termination. Avoid logging authentication material. Add tests that verify secrets are absent from the spawned process arguments.

### AUD-002 — High: The .env file is executed as Bash code

**File:** `bootstrap/config.sh` — `watchdog_load_config()`

The configuration loader uses `source "$WATCHDOG_ROOT/.env"` while automatic export is enabled. This means the configuration file is not parsed as inert key/value data: shell substitutions, commands, function definitions and other Bash syntax can execute with the watchdog's privileges.

The installer and npm launcher set restrictive permissions on generated configuration files, which is a useful mitigation. It does not change the execution semantics. A modified configuration file can execute arbitrary code as the account running the watchdog (commonly root for Docker access).

**Recommendation:**
Replace shell sourcing with a strict configuration parser for the supported `KEY=value` format. Define accepted keys, quoting/escaping rules, duplicate-key behavior and validation. Reject command substitutions, shell operators and unexpected syntax. Keep secrets out of child-process environments unless a specific integration needs them.

### AUD-003 — High: npm uninstaller can recursively delete an arbitrary configured directory

**File:** `bin/docker-watchdog-uninstall.js`

The uninstaller resolves `DOCKER_WATCHDOG_HOME` (or the derived XDG path) and, after the user types `REMOVE`, calls:

```js
fs.rmSync(projectRoot, { recursive: true, force: true });
```

It rejects the filesystem root and the exact home directory, but does not verify that the target is actually a Docker Watchdog-owned directory. A mistaken custom path can therefore delete unrelated data.

The confirmation is valuable, but the deletion target should be constrained independently of the confirmation.

**Recommendation:**
Create and verify an application-owned marker file during initialization. Before deletion, require a real directory (not a symlink), verify the marker contents and expected layout, and reject paths outside an explicitly supported base unless a separate deliberate override is provided. Print the canonical path and require confirmation that includes the path or a generated identifier. Add tests for symlink targets, unrelated directories and dangerous custom paths.

**Related check:** Review `uninstall.sh` with the same safety model for custom `DOCKER_WATCHDOG_INSTALL_DIR` values.

### AUD-004 — Medium: npm launcher changes permissions on an existing custom project directory

**File:** `bin/docker-watchdog.js`

The launcher creates the project root and then unconditionally applies `chmod 0700` to it. When `DOCKER_WATCHDOG_HOME` points to an existing directory that contains other data or is shared with another service, this changes that directory's permissions as a side effect.

**Recommendation:**
Only set the restrictive mode on a directory created by the launcher or on a verified application-owned directory. Do not silently change permissions on an arbitrary pre-existing parent. Validate symlinks and canonical paths before writing.

### AUD-005 — Medium: Watchtower marker storage is a shared trust boundary

**Files:**
- `src/integrations/watchtower/watchtower.sh`
- `src/legacy/check.sh`
- Watchtower setup in `docs/FEATURES.md`

The integration relies on marker files in a shared writable volume. Any container with write access to that volume can potentially create or remove marker files for other monitored containers. A compromised or misconfigured container could therefore suppress watchdog alerts and recovery for another service by creating a matching marker.

The fail-safe behavior for unreadable marker metadata is intentional, but it increases the importance of controlling who can write to the marker directory.

**Recommendation:**
Document the trust model explicitly. Minimize the number of containers with write access, use per-container or narrowly scoped marker paths where feasible, and validate marker ownership and file type. Consider a small trusted hook/helper or host-side event mechanism if the shared-volume model cannot provide sufficient isolation.

### AUD-006 — Medium: Active monitoring logic remains in the legacy module

**Files:**
- `src/core/application.sh`
- `src/legacy/check.sh`
- `bootstrap/bootstrap.sh`

`watchdog_application_check()` currently sources `src/legacy/check.sh`. The latter contains the complete monitoring loop, Docker state transitions, Watchtower coordination, recovery, notification dispatch, report generation and counters.

Consequently, the modular `src/core/` and `src/integrations/` structure does not yet represent the full application architecture. The legacy file is not dead code; it is the active implementation.

**Recommendation:**
Treat this as a controlled refactoring, not a deletion. Extract the workflow into an application/orchestration module and smaller units with explicit inputs/outputs, for example:
1. container discovery and snapshot
2. maintenance-window evaluation
3. state transition detection
4. recovery policy and execution
5. event/report recording
6. notification dispatch
7. report scheduling and delivery

Keep the current behavior stable with characterization tests before moving logic. Remove `src/legacy/` only after all runtime references and tests have been migrated.

### AUD-007 — Medium: Logs have no automatic rotation or retention policy

**Files:**
- `src/core/logger.sh`
- `.env.example`
- `bootstrap/config.sh`

Both `log/watchdog.log` and `log/monitoring.log` are append-only. The daily report journals have a cleanup mechanism, but the two operational logs do not have a corresponding rotation or size limit in the reviewed implementation.

A frequently scheduled watchdog can therefore grow these files indefinitely.

**Recommendation:**
Provide a documented logrotate configuration or implement a carefully synchronized size/retention policy. Rotation must account for the fact that checks may run every minute and multiple processes may be writing. Prefer standard host logrotate for system installations; document an equivalent approach for npm installations.

### AUD-008 — Medium: Integration tests do not cover the full transport/runtime surface

**Files:** `tests/`, `.github/workflows/ci.yml`

The suite has useful tests for CLI routing, state operations, report calculations, recovery policy, Watchtower marker expiry, installer behavior and mocked Docker/ntfy interactions.

Coverage gaps identified during review:
- No dedicated SMTP transport test was found comparable to the mocked ntfy transport test.
- Docker behavior is tested with a mock executable, not a real daemon/container lifecycle.
- No end-to-end Watchtower pre-update/post-update hook test verifies the shared-volume behavior.
- No test verifies that ntfy/SMTP credentials are absent from process arguments.
- No test verifies the uninstaller's behavior against unrelated directories and symlinked paths.
- No configuration-parser security tests exist because configuration is currently sourced as shell.

**Recommendation:**
Add isolated tests for each gap. Keep real Docker tests optional and run them in a dedicated integration job using disposable containers. Do not make ordinary CI depend on production credentials or external notification services.

### AUD-009 — Medium: State and marker key sanitization is lossy

**Files:**
- `src/core/state.sh` — `watchdog_state_path()`
- `src/integrations/watchtower/watchtower.sh` — `watchdog_watchtower_marker_path()`

Both functions replace unsupported characters with underscores. This is convenient for filenames, but it is not a reversible encoding. Distinct logical keys can map to the same filesystem name.

**Recommendation:**
Use a reversible encoding or a stable hash suffix for filesystem names. Keep the original logical key inside the file and verify it on read. Add collision tests. This is particularly important if future versions introduce additional key namespaces or broader container-name sources.

### AUD-010 — Low: GitHub Actions dependencies are not pinned to immutable commit SHAs

**File:** `.github/workflows/ci.yml`

The workflow references actions by version tags (for example, `actions/checkout@v5` and `actions/setup-node@v4`). Tags are more convenient to maintain but are mutable references.

**Recommendation:**
Pin third-party actions to full commit SHAs and retain a comment with the corresponding release tag. Use an automated update mechanism to keep pins current. Continue using the least-privilege workflow permissions already present (`contents: read`).

### AUD-011 — Low: Installer downloads a mutable branch archive by default

**File:** `install.sh`

The installer downloads an archive for the configured ref, defaulting to `main`. This is convenient for installation but does not provide a reproducible release artifact or independently verified checksum.

**Recommendation:**
Offer version/tag-based installation as the stable default, publish release checksums and verify them before extraction. Keep an explicit development mode for installing from `main`. Consider recording the installed source version and commit in the installation metadata.

### AUD-012 — Low: Watchtower documentation contains a label typo

**File:** `docs/FEATURES.md`

The Watchtower enable label is documented in one place as `com.centurylabs.watchtower.enable`. The expected namespace is `com.centurylinklabs.watchtower.enable`.

**Recommendation:**
Correct the label and search the complete documentation for other occurrences of the shortened/misspelled namespace. Add a documentation check for the canonical label.

### AUD-013 — Low: No dedicated security disclosure guidance was found

**Repository root:** no `SECURITY.md` was present in the reviewed tree.

**Recommendation:**
Add a security policy describing how to report vulnerabilities privately, expected response times and supported versions. Avoid asking reporters to publish exploitable details in public issues.

---

## 4. Structure and file-responsibility review

The repository's top-level organization is understandable:

| Path | Responsibility | Assessment |
|---|---|---|
| `bin/` | Node.js npm launchers | Appropriate boundary |
| `bootstrap/` | Runtime loading, configuration and dependencies | Appropriate, but config loader has too much security responsibility |
| `src/cli/` | CLI command dispatch and test commands | Appropriate; command implementation is concentrated in one file |
| `src/core/` | Logging, state, recovery, reports and orchestration | Good separation at file level; orchestration still delegates to legacy |
| `src/integrations/` | Docker, ntfy, SMTP and Watchtower adapters | Appropriate separation |
| `src/legacy/` | Previous monitoring implementation | Still active; migration is incomplete |
| `tests/` | Smoke, unit-like and integration tests | Good baseline; coverage gaps above |
| `docs/` | User-facing documentation | Useful and reasonably comprehensive |
| `.github/workflows/` | CI | Good baseline |

### Largest and most responsibility-heavy files

Sizes below are from the audited Git tree. Line counts are from the fetched file contents.

| File | Size | Lines | Responsibility assessment |
|---|---:|---:|---|
| `docs/FEATURES.md` | 20,391 B | — | Large user guide; split only if navigation becomes difficult |
| `README.md` | 17,736 B | — | Large entry document; consider moving detailed operating instructions to docs |
| `docs/CONFIGURATION.md` | 15,036 B | — | Configuration reference; size is reasonable for its purpose |
| `src/legacy/check.sh` | 9,392 B | 179 | **High responsibility concentration**; active orchestration monolith |
| `src/core/reports.sh` | 9,178 B | 171 | Multiple report responsibilities: journal persistence, aggregation, durations, scheduling and formatting |
| `install.sh` | 8,948 B | 204 | Installer, scheduler detection, systemd/cron creation and upgrade behavior |
| `src/cli/commands.sh` | 8,791 B | 162 | Notification test, report test, routing and CLI command output |
| `tests/run.sh` | 8,503 B | 187 | Main smoke suite and test orchestration |
| `bin/docker-watchdog.js` | 7,278 B | 166 | npm project initialization, migration, filesystem safety and process launch |
| `bootstrap/config.sh` | 6,919 B | 99 | Defaults, path normalization, validation and configuration loading |
| `tests/npm-cli.sh` | 7,276 B | 87 | npm initialization, migration, path and uninstall behavior |

File size alone is not a defect. The main concern is the number of independent responsibilities and the coupling between them. The 179-line active monitoring script is a higher-priority refactoring target than a similarly sized documentation file.

### Specific decomposition opportunities

1. **`src/core/reports.sh`:** separate journal storage, duration calculations, aggregation and report formatting/scheduling.
2. **`src/cli/commands.sh`:** move notification test and report test into dedicated command modules; leave dispatch in the CLI layer.
3. **`bootstrap/config.sh`:** separate parsing, defaults/path resolution and validation.
4. **`install.sh`:** separate platform detection, scheduler management and filesystem installation only if the installer continues to grow.
5. **`bin/docker-watchdog.js`:** isolate project-root safety, configuration migration and runtime launch into testable functions/modules.
6. **`tests/run.sh`:** keep it as a runner, but move test cases into focused files rather than adding further test logic there.

Do not split files solely to reach a target line count. Each module should have one coherent reason to change and a clear interface.

---

## 5. Security controls already present

The following controls are positive and should be retained:

- `.env` is excluded by `.gitignore`.
- The system installer creates the configuration with mode `0600` and preserves an existing configuration.
- The npm launcher creates its default project root with mode `0700` and the configuration with mode `0600`.
- npm configuration migration creates a mode-`0600` backup and uses a staged file plus rename.
- State values are written through a temporary file and atomic rename; state files are mode `0600`.
- The report journal directory is created with mode `0700`.
- The process lock prevents overlapping monitoring instances.
- Automatic recovery is opt-in per container and bounded by an attempt limit and cooldown.
- The Watchtower marker timeout prevents indefinite suppression after a missing post-update hook.
- SMTP header values and ntfy header values have line-break checks.
- GitHub Actions declares `contents: read` rather than broad write permissions.
- CI validates Bash syntax, ShellCheck warnings, smoke tests and npm package contents.
- Uninstallers require explicit confirmation before destructive removal.

These controls reduce risk, but they do not resolve the high-priority findings in section 3.

---

## 6. Tests and CI review

### Existing checks

The CI workflow currently performs:
- Required-file and executable checks
- Node.js syntax checks
- Bash syntax checks
- ShellCheck with warning severity
- Smoke and integration test scripts
- npm CLI tests
- Version consistency validation between `VERSION` and `package.json`
- npm package manifest validation
- Installation and execution from a packed npm archive
- Verification of npm project-root and configuration permissions

### Recommended additional test groups

| Test group | Required cases |
|---|---|
| Configuration security | Reject shell syntax, command substitution, malformed quoting, duplicate keys and unknown keys according to the chosen policy |
| Credential handling | Confirm secrets do not appear in child process command lines, logs or error output |
| npm filesystem safety | Existing unrelated directory, symlink, custom path, missing marker, invalid marker and interrupted cleanup |
| System uninstaller safety | Dangerous custom install paths, symlinked directories and unrelated command links |
| SMTP transport | STARTTLS, implicit TLS, auth, multiple recipients, invalid headers, timeout and failure propagation using a local test server/mock |
| Docker lifecycle | stopped, unhealthy, starting, inspect failure, daemon unavailable, restart success and restart failure |
| Watchtower lifecycle | marker creation/removal, stale marker, malformed marker, marker permissions and cross-container isolation |
| Report reliability | failed output retry, duplicate suppression, midnight boundary, daylight-saving transition and interrupted report delivery |
| Log operations | concurrent writers, rotation, permissions and disk-full behavior |

---

## 7. Operational and documentation review

### Logging

The project correctly separates:
- `log/monitoring.log`: externally meaningful monitoring events
- `log/watchdog.log`: internal diagnostics

Preserve this separation. Add rotation, retention and disk-full behavior. Document how to configure host logrotate for both system and npm installations.

### Runtime permissions and Docker access

The system installation normally runs as root to access the Docker daemon. Access to the Docker socket is effectively a highly privileged capability. Documentation should make this trust decision explicit and discourage granting Docker access to untrusted users or containers.

### npm package contents

The package uses an explicit `files` allowlist. It includes the runtime and user-facing root documentation, but does not include the `docs/` directory. This is not necessarily a defect because the repository hosts the full documentation, but it should be an intentional packaging decision.

### Versioning

The repository currently has matching `VERSION` and `package.json` values of `0.13.1`; CI checks this. Keep this invariant for future releases. Repository version metadata does not, by itself, prove that the version has been published to npm.

### Watchtower documentation

In addition to correcting the label typo, clarify that a writable shared volume is a security boundary: every container with write access may be able to influence marker state. Ensure examples use the exact same marker directory and filename convention as the runtime.

---

## 8. Recommended remediation order

This is a proposed order for follow-up work. It is not an authorization to implement changes.

### P0 — Security and destructive-operation safety

1. Remove credentials from curl command-line arguments.
2. Replace executable `.env` sourcing with safe configuration parsing.
3. Harden npm and system uninstall path validation.
4. Prevent npm initialization from changing permissions on unrelated existing directories.

### P1 — Runtime trust and architecture

5. Define and harden the Watchtower marker-volume trust model.
6. Add tests for credential exposure and destructive path handling.
7. Extract the active monitoring loop from `src/legacy/check.sh` into the modular application architecture.
8. Add SMTP transport tests and dedicated lifecycle integration coverage.

### P2 — Operational reliability and maintainability

9. Add log rotation and retention.
10. Decompose report, CLI and configuration modules along responsibility boundaries.
11. Make state/marker filename mapping collision-safe.
12. Add optional real-Docker integration tests.

### P3 — Supply chain and documentation

13. Pin GitHub Actions to immutable commit SHAs.
14. Add version/tag-based installer downloads with checksum verification.
15. Correct Watchtower documentation and add `SECURITY.md`.
16. Decide whether the npm package should include the detailed `docs/` directory.

---

## 9. Audit conclusion

Docker Watchdog has a solid functional foundation and a CI pipeline that is materially better than a script-only project with no automated validation. The monitoring/reporting behavior is separated into useful components, and the tests cover several important state and recovery cases.

The main risks are not cosmetic code-style issues. They concern credential exposure, configuration execution, destructive path safety, shared marker trust and the gap between the advertised modular architecture and the still-active legacy monitoring loop.

**Recommendation:** Address P0 security and data-loss findings before adding further monitoring features. Then complete the architecture migration with characterization tests, and only afterwards continue feature development.

---

## 10. Audit limitations

This document reflects the repository contents at the stated commit. Findings should be rechecked after remediation. It does not certify the security of the deployed server, Docker daemon, host operating system, npm registry account, GitHub account, external ntfy/SMTP services or Watchtower deployment. No credentials were accessed and no production services were contacted during this review.
