#!/usr/bin/env bash
# Static checks, following the shape of Kapiche's static-check contract (docs/static-checks.md).
#
#   scripts/check.sh [--only=TOOL[,TOOL...]]
#
#   --only   limit to some of: workflows shell dockerfile yaml
#
# Every tool runs over the whole repo: it is small enough that a full run takes seconds.
# Findings print one per line on stdout as `path:line:col: rule message`. Exit 0 clean,
# 1 findings, 2 a setup, usage or tool error (also when another tool found something).
set -uo pipefail

ALL_TOOLS=(workflows shell dockerfile yaml)
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$root" || exit 2
export NO_COLOR=1

note() { echo "check: $*" >&2; }
usage() {
  sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

only=""
for arg in "$@"; do
  case "$arg" in
    --only=*) only=${arg#--only=} ;;
    -h | --help) usage ;;
    *) note "unknown argument $arg"; usage ;;
  esac
done
tools=("${ALL_TOOLS[@]}")
if [ -n "$only" ]; then
  IFS=, read -ra tools <<<"$only"
  for t in "${tools[@]}"; do
    [[ " ${ALL_TOOLS[*]} " == *" $t "* ]] || { note "unknown tool '$t' in --only"; exit 2; }
  done
fi

# shellcheck source=scripts/lint-tools.sh
source scripts/lint-tools.sh
scratch=$(mktemp -d) || exit 2
trap 'rm -rf "$scratch"' EXIT

# Tracked and untracked (not ignored) files matching git pathspecs, NUL-separated.
files() { git ls-files -z --cached --others --exclude-standard -- "$@"; }
need() { [ -x "$1" ] || { note "missing $1: run scripts/lint-tools.sh"; return 2; }; }

run_workflows() {
  need "$ACTIONLINT" && need "$SHELLCHECK" && need "$ZIZMOR" || return 2
  local workflows result=0 out status
  mapfile -d '' -t workflows < <(files '.github/workflows/*.yml' '.github/workflows/*.yaml')
  [ ${#workflows[@]} -gt 0 ] || return 0

  # shellcheck disable=SC2016 # the $e in the format is actionlint's Go template, not shell
  out=$("$ACTIONLINT" -shellcheck "$SHELLCHECK" -no-color \
    -format '{{range $e := .}}{{$e.Filepath}}:{{$e.Line}}:{{$e.Column}}: actionlint/{{$e.Kind}} {{$e.Message}}
{{end}}' "${workflows[@]}")
  status=$?
  case $status in
    0) ;;
    1) printf '%s\n' "$out"; result=1 ;;
    *) note "actionlint failed (exit $status)"; return 2 ;;
  esac

  # --offline: no token needed, and the audits that query GitHub are skipped.
  out=$("$ZIZMOR" --offline --no-progress --format json-v1 "${workflows[@]}" 2>"$scratch/zizmor.err")
  status=$?
  if [ "$status" -eq 0 ] || [ "$status" -ge 10 ]; then
    python3 -I scripts/findings.py zizmor <<<"$out"
    status=$?
    [ "$status" -le 1 ] || return 2
    [ "$status" -eq 1 ] && result=1
  else
    note "zizmor failed (exit $status): $(cat "$scratch/zizmor.err")"
    return 2
  fi
  return "$result"
}

run_shell() {
  need "$SHELLCHECK" || return 2
  local scripts out status
  mapfile -d '' -t scripts < <(files '*.sh')
  [ ${#scripts[@]} -gt 0 ] || return 0
  out=$("$SHELLCHECK" -f gcc "${scripts[@]}")
  status=$?
  case $status in
    0) return 0 ;;
    1) sed -E 's/^(.+):([0-9]+):([0-9]+): [a-z]+: (.*) \[(SC[0-9]+)\]$/\1:\2:\3: \5 \4/' <<<"$out"; return 1 ;;
    *) note "shellcheck failed (exit $status)"; return 2 ;;
  esac
}

run_dockerfile() {
  need "$HADOLINT" || return 2
  local dockerfiles out status
  mapfile -d '' -t dockerfiles < <(files 'Dockerfile' '**/Dockerfile' '*.Dockerfile' 'Containerfile' '**/Containerfile')
  [ ${#dockerfiles[@]} -gt 0 ] || return 0
  # --no-fail: the exit status then means "hadolint ran", and the output says whether it found anything.
  out=$("$HADOLINT" --no-color --no-fail --format tty "${dockerfiles[@]}")
  status=$?
  [ "$status" -eq 0 ] || { note "hadolint failed (exit $status)"; return 2; }
  [ -n "$out" ] || return 0
  # `path:line RULE severity: message` -> `path:line:1: hadolint/RULE message`
  sed -E 's/^([^:]+):([0-9]+) ([A-Z]+[0-9]+) [a-z]+: (.*)$/\1:\2:1: hadolint\/\3 \4/' <<<"$out"
  return 1
}

run_yaml() {
  local yamllint
  yamllint=$(command -v yamllint) || { note "missing yamllint: pip install --require-hashes -r .github/requirements/yamllint.txt"; return 2; }
  local out status
  out=$("$yamllint" --config-file .yamllint.yml --format parsable --strict .)
  status=$?
  case $status in
    0) return 0 ;;
    1 | 2)
      [ -n "$out" ] || { note "yamllint failed (exit $status)"; return 2; }
      # `path:line:col: [level] message (rule)` -> `path:line:col: yamllint/rule message`
      sed -E 's/^(.+):([0-9]+):([0-9]+): \[[a-z]+\] (.*) \(([a-z-]+)\)$/\1:\2:\3: yamllint\/\5 \4/; s/^\.\///' <<<"$out"
      return 1
      ;;
    *) note "yamllint failed (exit $status)"; return 2 ;;
  esac
}

overall=0
for t in "${tools[@]}"; do
  case "$t" in
    workflows) run_workflows ;;
    shell) run_shell ;;
    dockerfile) run_dockerfile ;;
    yaml) run_yaml ;;
  esac
  status=$?
  if [ "$status" -eq 2 ]; then
    overall=2
  elif [ "$status" -eq 1 ] && [ "$overall" -eq 0 ]; then
    overall=1
  fi
done
exit "$overall"
