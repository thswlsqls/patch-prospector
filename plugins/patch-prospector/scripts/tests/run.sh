#!/usr/bin/env bash
# Run every test_*.sh in this folder. Needs only bash, git and perl.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 2
files=0; failed=0
for file in test_*.sh; do
    [ -f "$file" ] || continue
    files=$((files + 1))
    printf '== %s\n' "$file"
    "$BASH" "$file" || failed=$((failed + 1))
done
[ "$files" -gt 0 ] || { echo 'no test files found' >&2; exit 2; }
printf '\n%s test files, %s failed\n' "$files" "$failed"
[ "$failed" -eq 0 ]
