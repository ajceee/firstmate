#!/usr/bin/env bash
# Route one routing tie-break through Jev and print the winning candidate.
#
# Usage:
#   fm-jev-route.sh --candidates <json-array> --task <text> [--notes <json-object>]
#                   [--min-confidence <0-1>] [--timeout <secs>]
#
# The candidates array lists model ids in the caller's existing preference
# order, e.g. '["cmd/deepseek-v4.1-flash","cmd/laguna-s-2.1-free"]'. Jev picks
# among them with a Choice question (plus an explicit "other" escape hatch),
# preferring the cheapest, most token-efficient capable model. --notes maps a
# candidate id to cost/capability facts (e.g. '{"a":"subscription, cheap"}').
# Prints the winning candidate id and exits 0 only when it is a listed
# candidate with confidence >= --min-confidence (default 0.5). A Jev failure,
# "other", or low confidence is fail-closed: prints "none" and exits 1 so the
# caller keeps its own default routing instead of acting on a weak decision.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-jev-lib.sh
. "$SCRIPT_DIR/fm-jev-lib.sh"

die() { printf 'error: %s\n' "$1" >&2; exit 2; }

CANDIDATES="" TASK="" TIMEOUT=30 NOTES='{}' MIN_CONF=0.5

while [ "$#" -gt 0 ]; do
  case "$1" in
    --candidates) [ -n "${2-}" ] || die "--candidates needs a value"; CANDIDATES=$2; shift 2 ;;
    --task) [ -n "${2-}" ] || die "--task needs a value"; TASK=$2; shift 2 ;;
    --timeout) [ -n "${2-}" ] || die "--timeout needs a value"; TIMEOUT=$2; shift 2 ;;
    --notes) [ -n "${2-}" ] || die "--notes needs a value"; NOTES=$2; shift 2 ;;
    --min-confidence) [ -n "${2-}" ] || die "--min-confidence needs a value"; MIN_CONF=$2; shift 2 ;;
    --) shift; break ;;
    *) die "unknown flag: $1" ;;
  esac
done

[ -n "$CANDIDATES" ] || die "--candidates is required"
[ -n "$TASK" ] || die "--task is required"

COUNT=$(printf '%s' "$CANDIDATES" | jq -r 'if type == "array" and length > 0 then length else empty end' 2>/dev/null) ||
  die "--candidates must be a non-empty JSON array"
[ "$COUNT" -ge 2 ] || die "need at least 2 candidates for a tie-break"

printf '%s' "$NOTES" | jq -e 'type == "object"' >/dev/null 2>&1 || die "--notes must be a JSON object"
awk -v t="$MIN_CONF" 'BEGIN { exit !(t >= 0 && t <= 1) }' 2>/dev/null || die "--min-confidence must be 0-1"

QUESTIONS=$(printf '%s' "$CANDIDATES" | jq -c --argjson notes "$NOTES" '
  (reduce .[] as $c ({}; . + {($c): ("Model route " + $c + (if $notes[$c] then ": " + $notes[$c] else "" end))})) + {other: "None of the listed candidates fits; needs human routing"}
  | {route: {type: "choice", instructions: "Pick the cheapest, most token-efficient candidate model that can still complete this task correctly. Use other only when no candidate is capable.", criteria: .}}') ||
  die "failed to build routing question"

RESPONSE=$(fm_jev_call --state "$TASK" --questions "$QUESTIONS" --timeout "$TIMEOUT" 2>/dev/null) || {
  printf 'none\n'
  exit 1
}
WINNER=$(fm_jev_answer_field "$RESPONSE" route choice 2>/dev/null) || {
  printf 'none\n'
  exit 1
}
[ "$WINNER" = "other" ] && { printf 'none\n'; exit 1; }
printf '%s' "$CANDIDATES" | jq -e --arg w "$WINNER" 'map(. == $w) | any' >/dev/null 2>&1 || { printf 'none\n'; exit 1; }
CONF=$(fm_jev_answer_field "$RESPONSE" route confidence 2>/dev/null) || CONF=0
awk -v c="$CONF" -v m="$MIN_CONF" 'BEGIN { exit !(c + 0 >= m + 0) }' || { printf 'none\n'; exit 1; }
printf '%s\n' "$WINNER"
