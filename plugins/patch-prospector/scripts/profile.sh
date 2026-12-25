#!/usr/bin/env bash
# Find the profile of a project without starting a run.
#
#   profile.sh --work-dir <dir> --repo-dir <dir>
#
# Prints KEY=VALUE lines: PROFILE, UPSTREAM, DEFAULT_BRANCH, REPO_DIR, RUNS_DIR, WORKTREES_DIR,
# LEARNINGS_FILE, TEMPLATE_CANDIDATE, TEMPLATE_PR, TEMPLATE_ISSUE_BUG, TEMPLATE_ISSUE_FEATURE.
# Exits with 2 and a message on stderr if the project cannot be used.
set -uo pipefail
PLUGIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$PLUGIN_DIR/scripts/common.sh" || exit 2

WORK_DIR=""; REPO_ARG=""
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || die "$1 needs a value"
    case "$1" in
        --work-dir) WORK_DIR="$2" ;;
        --repo-dir) REPO_ARG="$2" ;;
        *) die "unknown argument: $1" ;;
    esac
    shift 2
done

load_project "$WORK_DIR" "$REPO_ARG"
print_project "$PLUGIN_DIR/templates"
