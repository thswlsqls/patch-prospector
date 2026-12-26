#!/usr/bin/env bash
# Run a gh command that reads, and mark the text in its output that GitHub hides from people.
#
#   gh-read.sh <gh arguments>    for example: gh-read.sh issue view 12 -R owner/repo --json title,body
#
# The status is that of gh, or 2 if the command could change something: the submission guard asks
# a person only about gh itself, so this script must not be a way around it.

. "$(dirname "${BASH_SOURCE[0]}")/common.sh" || exit 2

case "${1:-} ${2:-}" in
    'issue view' | 'issue list' | 'pr view' | 'pr list' | 'pr diff' | 'pr checks') ;;
    'release view' | 'release list' | 'repo view' | 'label list' | 'search '?*) ;;
    'api '?*)
        # Take only the options that read. A method, a field or an input could change something.
        skip=''
        for arg in "${@:2}"; do
            if [ -n "$skip" ]; then skip=''; continue; fi
            case "$arg" in
                -H | -q | -t | -p | --header | --jq | --template | --preview | --cache) skip=yes ;;
                -[Hqtp]?* | --header=* | --jq=* | --template=* | --preview=* | --cache=*) ;;
                -i | --include | --paginate | --slurp | --silent | --verbose) ;;
                -*) die "gh-read.sh only reads. It does not take $arg" ;;
            esac
        done ;;
    *) die "gh-read.sh only reads: issue, pr, release, repo, label, search or api, with view, list, diff or checks" ;;
esac

set -o pipefail
gh "$@" | gh_strip
