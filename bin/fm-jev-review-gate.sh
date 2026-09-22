#!/usr/bin/env bash
# Ask Jev whether a task/review item needs human review; print review|auto.
#
# Usage:
#   fm-jev-review-gate.sh --task <text> [--threshold <0-1>] [--timeout <secs>]
#
# Uses a Noul question ("does this need human review?") with default threshold
# 0.5: noul >= threshold prints "review", else "auto". Exit 0 on a real
# decision. Fail-closed: any Jev failure prints "review" and exits 1 so the
# item lands in the review queue instead of auto-proceeding on no evidence.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-jev-lib.sh
. "$SCRIPT_DIR/fm-jev-lib.sh"

die() { printf 'error: %s\n' "$1" >&2; exit 2; }

TASK="" THRESHOLD=0.5 TIMEOUT=30

while [ "$#" -gt 0 ]; do
  case "$1" in
    --task) [ -n "${2-}" ] || die "--task needs a value"; TASK=$2; shift 2 ;;
    --threshold) [ -n "${2-}" ] || die "--threshold needs a value"; THRESHOLD=$2; shift 2 ;;
    --timeout) [ -n "${2-}" ] || die "--timeout needs a value"; TIMEOUT=$2; shift 2 ;;
    --) shift; break ;;
    *) die "unknown flag: $1" ;;
  esac
done

[ -n "$TASK" ] || die "--task is required"
case "$THRESHOLD" in
  ''|*[!0-9.]*|.*|*.|*.*.*) die "--threshold must be a number 0-1" ;;
esac
awk -v t="$THRESHOLD" 'BEGIN { exit !(t >= 0 && t <= 1) }' || die "--threshold must be 0-1"

QUESTIONS='{"needs_review":{"type":"noul","instructions":"Does this task need human review before proceeding? Answer yes for consequential, ambiguous, permission-changing, or uncertain work.","criteria":{"true":"Needs a human reviewer","false":"Safe to proceed automatically"}}}'

RESPONSE=$(fm_jev_call --state "$TASK" --questions "$QUESTIONS" --timeout "$TIMEOUT" 2>/dev/null) || {
  printf 'review\n'
  exit 1
}
NOUL=$(fm_jev_answer_field "$RESPONSE" needs_review noul 2>/dev/null) || {
  printf 'review\n'
  exit 1
}
if awk -v n="$NOUL" -v t="$THRESHOLD" 'BEGIN { exit !(n >= t) }'; then
  printf 'review\n'
else
  printf 'auto\n'
fi
