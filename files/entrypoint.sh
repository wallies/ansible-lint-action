#! /usr/bin/env bash

set -Eeuo pipefail
set -x

# Filter out arguments that are not available to this action. The kept options go into the
# global array `opts`, one argument per element, so no value is ever re-parsed by the shell.
# args:
#   $@: Arguments to be filtered
parse_args() {
  opts=()
  while (( "$#" )); do
    case "$1" in
      -q|--quiet)
        opts+=(-q)
        shift
        ;;
      -c)
        opts+=(-c "$2")
        shift 2
        ;;
      -p)
        opts+=(-p)
        shift
        ;;
      -r)
        opts+=(-r "$2")
        shift 2
        ;;
      -R)
        opts+=(-R)
        shift
        ;;
      -t)
        opts+=(-t "$2")
        shift 2
        ;;
      -x)
        opts+=(-x "$2")
        shift 2
        ;;
      --exclude)
        opts+=("--exclude=$2")
        shift 2
        ;;
      --no-color)
        opts+=(--no-color)
        shift
        ;;
      --parseable-severity)
        opts+=(--parseable-severity)
        shift
        ;;
      --) # end argument parsing
        shift
        break
        ;;
      -*) # unsupported flags
        >&2 echo "ERROR: Unsupported flag: '$1'"
        exit 1
        ;;
      *) # positional arguments
        shift  # ignore
        ;;
    esac
  done

  return 0
}

override_python_packages() {
  local pkgs=()
  # One requirement per word or line; read -d '' returns 1 at the end of input.
  read -r -d '' -a pkgs <<<"${OVERRIDE-}" || true
  if [[ ${#pkgs[@]} -gt 0 ]]; then
    pip install "${pkgs[@]}"
    pip check
  fi
  >&2 echo "Completed installing override dependencies..."
}

# Generates client.
# args:
#   $@: additional options
# env:
#   [required] TARGETS : Files or directories (i.e., playbooks, tasks, handlers etc..) to be linted
ansible::lint() {

  # set working directory
  if [ "${WORKING_DIR}" != "" ] && [ "${WORKING_DIR}" != "." ]; then
    GITHUB_WORKSPACE="/github/workspace/${WORKING_DIR}"
  else
    GITHUB_WORKSPACE="/github/workspace"
  fi

  : "${TARGETS?No targets to check. Nothing to do.}"
  : "${GITHUB_WORKSPACE?GITHUB_WORKSPACE has to be set. Did you use the actions/checkout action?}"
  pushd "${GITHUB_WORKSPACE}"

  override_python_packages
  # action.yml passes the `args` input as one argument: split it on whitespace, without the
  # glob expansion or re-evaluation an unquoted $@ or eval would also do.
  local words=()
  read -r -d '' -a words <<<"$*" || true
  parse_args "${words[@]}"

  # Enable recursive glob patterns, such as '**/*.yml'.
  shopt -s globstar
  # shellcheck disable=SC2086 # TARGETS is a list of paths and globs: split and expand it on purpose
  ansible-lint -v --force-color "${opts[@]}" ${TARGETS}
  shopt -u globstar
}


args=("$@")

if [ "$0" = "${BASH_SOURCE[*]}" ] ; then
  >&2 printf '\nRunning Ansible Lint...\n\n'
  ansible::lint "${args[@]}"
fi
