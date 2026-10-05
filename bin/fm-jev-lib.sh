# shellcheck shell=bash
# Shared Jev (TypeSafe System One) decision-call helpers.
# Usage: . bin/fm-jev-lib.sh
#
# Jev is a decision-only model: it judges/chooses/scores among options the
# caller defines via POST <endpoint> {model, state, questions}. It is never a
# chat model and must never receive /chat/completions traffic.
#
# Auth is env-only and never committed: OPENCODE_ZEN_KEY (OpenCode Zen key).
# Model order is fixed: jev-1.13-free first, paid jev-1.13 as fallback.
# Every function is fail-closed: missing key, missing node, network error, or
# non-200 response returns nonzero and prints no fabricated answer.

FM_JEV_ENDPOINT_DEFAULT="https://opencode.ai/zen/v1/systemone"
FM_JEV_MODEL_FREE="jev-1.13-free"
FM_JEV_MODEL_PAID="jev-1.13"

fm_jev_endpoint() { printf '%s\n' "${FM_JEV_ENDPOINT:-$FM_JEV_ENDPOINT_DEFAULT}"; }

fm_jev_key() {
  if [ -n "${OPENCODE_ZEN_KEY:-}" ]; then
    printf '%s' "$OPENCODE_ZEN_KEY"
    return 0
  fi
  local root="${FM_ROOT:-}"
  if [ -z "$root" ] && [ -n "${BASH_SOURCE[0]:-}" ]; then
    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  fi
  local envfile="${root:+$root/.env}"
  local line val
  if [ -n "$envfile" ] && [ -f "$envfile" ]; then
    line=$(grep -E '^[[:space:]]*OPENCODE_ZEN_KEY[[:space:]]*=' "$envfile" 2>/dev/null | tail -n 1)
    if [ -n "$line" ]; then
      val=${line#*=}
      val=$(printf '%s' "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/")
      if [ -n "$val" ]; then
        printf '%s' "$val"
        return 0
      fi
    fi
  fi
  return 1
}

# fm_jev_available: 0 when node exists and a key is set (no network call).
fm_jev_available() {
  command -v node >/dev/null 2>&1 || return 1
  fm_jev_key >/dev/null 2>&1 || return 1
  return 0
}

# fm_jev_build_request <state> <questions-json> <model> <outfile>
# Writes the SystemOne request body to <outfile>. Validates JSON shape.
fm_jev_build_request() {
  local state=$1 questions=$2 model=$3 outfile=$4
  [ -n "$state" ] || { printf 'error: fm_jev_build_request needs a state\n' >&2; return 2; }
  [ -n "$model" ] || { printf 'error: fm_jev_build_request needs a model\n' >&2; return 2; }
  printf '%s' "$questions" | jq -e 'type == "object"' >/dev/null 2>&1 ||
    { printf 'error: questions must be a JSON object\n' >&2; return 2; }
  jq -n --arg model "$model" --arg state "$state" --argjson questions "$questions" \
    '{model: $model, state: $state, questions: $questions}' > "$outfile" 2>/dev/null ||
    { printf 'error: failed to build Jev request\n' >&2; return 2; }
}

# fm_jev_post <request-file> <model> [timeout-secs]
# POSTs one request with one model. Prints raw response body on HTTP 200.
fm_jev_post() {
  local request_file=$1 model=$2 timeout_secs=${3:-30} key endpoint
  key=$(fm_jev_key) || { printf 'error: OPENCODE_ZEN_KEY is not set\n' >&2; return 1; }
  endpoint=$(fm_jev_endpoint)
  [ -f "$request_file" ] || { printf 'error: request file missing: %s\n' "$request_file" >&2; return 2; }
  case "$timeout_secs" in
    ''|*[!0-9]*|0) printf 'error: timeout must be a positive integer\n' >&2; return 2 ;;
  esac
  FM_JEV_KEY="$key" FM_JEV_ENDPOINT="$endpoint" FM_JEV_MODEL="$model" \
    FM_JEV_REQUEST="$request_file" FM_JEV_TIMEOUT_MS="$((timeout_secs * 1000))" \
    node -e '
(async () => {
  const fs = require("fs");
  const request = JSON.parse(fs.readFileSync(process.env.FM_JEV_REQUEST, "utf8"));
  request.model = process.env.FM_JEV_MODEL;
  let res;
  try {
    res = await fetch(process.env.FM_JEV_ENDPOINT, {
      method: "POST",
      headers: {
        Authorization: "Bearer " + process.env.FM_JEV_KEY,
        "Content-Type": "application/json"
      },
      body: JSON.stringify(request),
      signal: AbortSignal.timeout(Number(process.env.FM_JEV_TIMEOUT_MS))
    });
  } catch (e) {
    console.error("error: jev request failed: " + e.message);
    process.exit(1);
  }
  const text = await res.text();
  if (res.status !== 200) {
    console.error("error: jev HTTP " + res.status + ": " + text.slice(0, 500));
    process.exit(1);
  }
  console.log(text);
})().catch((e) => { console.error("error: " + (e && e.message || e)); process.exit(1); });'
}

# fm_jev_call --state <text> --questions <json> [--model <id>] [--timeout <secs>]
# Tries jev-1.13-free, then paid jev-1.13 (unless --model pins one).
# Prints the winning raw response JSON. Fail-closed on every path.
fm_jev_call() {
  local state="" questions="" model="" timeout=30
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --state) [ -n "${2-}" ] || { printf 'error: --state needs a value\n' >&2; return 2; }; state=$2; shift 2 ;;
      --questions) [ -n "${2-}" ] || { printf 'error: --questions needs a value\n' >&2; return 2; }; questions=$2; shift 2 ;;
      --model) [ -n "${2-}" ] || { printf 'error: --model needs a value\n' >&2; return 2; }; model=$2; shift 2 ;;
      --timeout) [ -n "${2-}" ] || { printf 'error: --timeout needs a value\n' >&2; return 2; }; timeout=$2; shift 2 ;;
      --) shift; break ;;
      *) printf 'error: unknown flag: %s\n' "$1" >&2; return 2 ;;
    esac
  done
  [ -n "$state" ] || { printf 'error: --state is required\n' >&2; return 2; }
  [ -n "$questions" ] || { printf 'error: --questions is required\n' >&2; return 2; }
  fm_jev_available || { printf 'error: jev unavailable (need node + OPENCODE_ZEN_KEY)\n' >&2; return 1; }
  local lab request_file models m
  lab=$(mktemp -d "${TMPDIR:-/tmp}/fm-jev.XXXXXX") || return 1
  request_file="$lab/request.json"
  if [ -n "$model" ]; then
    models=$model
  else
    models="$FM_JEV_MODEL_FREE $FM_JEV_MODEL_PAID"
  fi
  for m in $models; do
    fm_jev_build_request "$state" "$questions" "$m" "$request_file" || { rm -rf "$lab"; return 2; }
    if fm_jev_post "$request_file" "$m" "$timeout"; then
      rm -rf "$lab"
      return 0
    fi
    printf 'warning: jev model %s failed, trying next\n' "$m" >&2
  done
  rm -rf "$lab"
  printf 'error: all jev models failed\n' >&2
  return 1
}

# fm_jev_answer_field <response-json> <question-id> <field>
# Extracts one answer field (e.g. choice, noul, score, confidence) via jq.
fm_jev_answer_field() {
  local response=$1 qid=$2 field=$3
  [ -n "$qid" ] && [ -n "$field" ] || { printf 'error: need question id and field\n' >&2; return 2; }
  printf '%s' "$response" | jq -re --arg q "$qid" --arg f "$field" '.answers[$q][$f]' 2>/dev/null ||
    { printf 'error: missing answers.%s.%s\n' "$qid" "$field" >&2; return 1; }
}
