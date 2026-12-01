#!/bin/sh
# Check `haven check -o json` output against ci/allowed-failures.txt.
#
# Every compliancy check must report YES unless it is listed in the allowed
# failures file. Checks that are new in a Haven release are therefore held
# to the same rule and fail immediately when they do not pass.
#
# Usage: scripts/haven-regression.sh <haven-result.json> [allowed-failures-file]
set -eu

RESULT=${1:?usage: $0 <haven-result.json> [allowed-failures-file]}
ALLOWED=${2:-$(dirname "$0")/../ci/allowed-failures.txt}

allowed() {
  grep -v '^[[:space:]]*#' "$ALLOWED" | grep -qx "$1"
}

count=$(jq '.CompliancyChecks.Results | length' "$RESULT")
if [ "$count" -eq 0 ]; then
  echo "no compliancy check results in $RESULT" >&2
  exit 1
fi

printf '%-20s %-10s %s\n' CHECK RESULT STATUS
failed=0
for line in $(jq -r '.CompliancyChecks.Results[] | "\(.Name)=\(.Result)"' "$RESULT"); do
  name=${line%%=*}
  result=${line#*=}
  if [ "$result" = "YES" ]; then
    if allowed "$name"; then
      status="ok (now passing; remove from $(basename "$ALLOWED"))"
    else
      status=ok
    fi
  elif allowed "$name"; then
    status="allowed failure"
  else
    status=REGRESSION
    failed=1
  fi
  printf '%-20s %-10s %s\n' "$name" "$result" "$status"
done

# Entries in the allowed list that the checker no longer reports.
for name in $(grep -v '^[[:space:]]*#' "$ALLOWED" | grep -v '^[[:space:]]*$'); do
  jq -e --arg n "$name" '.CompliancyChecks.Results[] | select(.Name == $n)' "$RESULT" >/dev/null ||
    printf '%-20s %-10s %s\n' "$name" - "not reported by checker; remove from $(basename "$ALLOWED")"
done

exit $failed
