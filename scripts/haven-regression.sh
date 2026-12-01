#!/bin/sh
# Compare `haven check -o json` output against ci/expected-passing.txt.
# Exits non-zero if any expected check does not report YES.
#
# Usage: scripts/haven-regression.sh <haven-result.json> [expected-file]
set -eu

RESULT=${1:?usage: $0 <haven-result.json> [expected-file]}
EXPECTED=${2:-$(dirname "$0")/../ci/expected-passing.txt}

printf '%-20s %-10s %s\n' CHECK RESULT STATUS
failed=0
for name in $(grep -v '^\s*#' "$EXPECTED" | grep -v '^\s*$'); do
  result=$(jq -r --arg n "$name" \
    '.CompliancyChecks.Results[] | select(.Name == $n) | .Result' "$RESULT")
  if [ "$result" = "YES" ]; then
    status=ok
  else
    status=REGRESSION
    failed=1
  fi
  printf '%-20s %-10s %s\n' "$name" "${result:-MISSING}" "$status"
done

# Report checks that pass but are not (yet) expected to.
jq -r '.CompliancyChecks.Results[] | select(.Result == "YES") | .Name' "$RESULT" |
  while read -r name; do
    grep -qx "$name" "$EXPECTED" ||
      printf '%-20s %-10s %s\n' "$name" YES "newly passing; add to $(basename "$EXPECTED")"
  done

exit $failed
