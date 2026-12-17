# Static checks

This repo's checks follow the shape of Kapiche's shared static-check contract (Kapiche/static-checks
`docs/contract.md`), the same as wallies/eslint-annotate-action. The scripts are this repo's own,
written from the public tools; this repo has no Node, so the report parsing is in Python.

## Commands

| Command                                   | What it does                                                                      |
| ----------------------------------------- | --------------------------------------------------------------------------------- |
| `scripts/lint-tools.sh [TOOL...]`         | Downloads the pinned, checksum-verified binaries (once per machine)               |
| `scripts/check.sh`                        | Every check over the whole repo                                                   |
| `scripts/check.sh --only=TOOL[,TOOL...]`  | Some of `workflows`, `shell`, `dockerfile`, `yaml`                                |
| `scripts/check-secrets.sh --staged`       | gitleaks over the staged changes (the pre-commit hook runs this)                  |
| `scripts/check-secrets.sh --range A..B`   | gitleaks over every commit in `A..B` (CI runs this over a PR's commits)           |

yamllint is a Python package: install it hash-pinned with
`pip install --require-hashes --no-deps -r .github/requirements/yamllint.txt` (in a venv).

Findings print one per line as `path:line:col: rule message`. Exit 0 is clean, 1 is findings, 2 is
a setup, usage or tool error, even when another tool found something.

## Tools

| Tool       | Version                                | Scope                                                      | Config                         |
| ---------- | -------------------------------------- | ---------------------------------------------------------- | ------------------------------ |
| actionlint | `scripts/lint-tools.sh`                | `.github/workflows/`, with shellcheck on `run:`            | -                              |
| zizmor     | `scripts/lint-tools.sh`                | `.github/workflows/` (offline audits)                      | -                              |
| shellcheck | `scripts/lint-tools.sh`                | `*.sh`                                                     | -                              |
| hadolint   | `scripts/lint-tools.sh`                | `Dockerfile`                                               | -                              |
| yamllint   | `.github/requirements/yamllint.txt`    | every YAML file                                            | `.yamllint.yml`                |
| gitleaks   | `scripts/lint-tools.sh`                | staged changes; a PR's commits in CI                       | `.gitleaks.toml`               |
| trivy      | `scripts/lint-tools.sh`                | CVEs in `requirements.txt` and the built image, the Dockerfile's misconfigurations, secrets | `.trivyignore.yaml` |

`scripts/lint-tools.sh` installs a binary only if its sha256 matches the table in the script.

## Pinning

- **Actions** are pinned to full commit SHAs, with the version in a comment, and Dependabot
  updates them.
- **The base image** is pinned by digest (`python:<version>-slim@sha256:...`).
- **Python packages** are pinned with hashes: `requirements.txt` is compiled from
  `requirements.in` with `pip-compile --generate-hashes --allow-unsafe --strip-extras`, and the
  Dockerfile installs it with `--require-hashes --no-deps`. Edit `requirements.in`, then
  recompile; Dependabot does the same for its updates. `.github/requirements/yamllint.txt` works
  the same way.
- Dependabot waits 7 days after a release before proposing it (security updates are not delayed).

## Suppressions

Every suppression names the rule and gives a reason.

- **shellcheck**: `# shellcheck disable=SC2086 # <reason>` on the line before the finding.
- **zizmor**: `# zizmor: ignore[<audit>] <reason>` at the end of a line the finding spans.
- **hadolint**: `# hadolint ignore=DL3008` on the line before the instruction, with the reason in
  a comment.
- **trivy**: an entry in `.trivyignore.yaml` naming the ID and path, with a `statement`.
- **gitleaks**: an `[[allowlists]]` entry in `.gitleaks.toml` with `targetRules` and a
  `description`, matched as narrowly as possible. Inline `gitleaks:allow` comments are ignored, a
  `.gitleaksignore` is refused, and before each scan the config must still catch a freshly
  generated fake GitHub token. CI scans a PR's commits with the **base branch's** script and
  config, so a PR cannot loosen the scan of its own commits; review changes to `.gitleaks.toml`,
  `scripts/check-secrets.sh` and `check-secrets.yml` together.

## CI

- `static-checks.yml` runs `scripts/check.sh`; a problem matcher turns each finding into an error
  annotation, and the output runs under `::stop-commands::` so a crafted file name cannot issue a
  workflow command.
- `check-secrets.yml` runs gitleaks over the commits a PR or a push adds.
- `build-container-image.yml` builds the image and runs trivy over the repo and the image, on
  every PR, on `main`, and weekly for newly published CVEs.
- `dependency-review.yml` and `scorecards.yml` as before.
- Every job runs `step-security/harden-runner` with `egress-policy: block` and an allowlist of the
  hosts it needs, and every checkout sets `persist-credentials: false`.
