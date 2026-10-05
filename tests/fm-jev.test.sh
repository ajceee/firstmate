#!/usr/bin/env bash
# Unit tests for bin/fm-jev-lib.sh, bin/fm-jev-route.sh, bin/fm-jev-review-gate.sh.
# All network paths are stubbed with a fake `node`; failure paths stay
# fail-closed. No OPENCODE_ZEN_KEY fixture is committed (env-only secret).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
BIN="$FM_ROOT/bin"

LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-jev.XXXXXX")
FAKEBIN="$LAB/fakebin"
mkdir -p "$FAKEBIN"

cleanup() { rm -rf "$LAB"; }
trap cleanup EXIT

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1"; }

# Fake node: behavior selected by FM_JEV_FAKE_MODE.
#   free-ok        -> 200 for jev-1.13-free (choice winner or noul 0.9 by payload)
#   free-500       -> 500 for free, 200 for paid (tests paid fallback)
#   all-500        -> 500 for everything (tests fail-closed ladder)
#   route-other    -> choice=other (tests fail-closed on other)
#   route-low-conf -> choice=model-a, confidence=0.3 (tests confidence gate)
cat > "$FAKEBIN/node" <<'NODE'
#!/usr/bin/env bash
mode="${FM_JEV_FAKE_MODE:-free-ok}"
model="${FM_JEV_MODEL:-}"
req="${FM_JEV_REQUEST:-}"
case "$mode" in
  free-ok)
    qid=$(jq -r ".questions | keys[0]" "$req" 2>/dev/null)
    if [ "$qid" = "route" ]; then
      printf '{"model":"%s","answers":{"route":{"type":"choice","choice":"model-b","probabilities":{"model-a":0.2,"model-b":0.8},"confidence":0.7}},"usage":{"input_tokens":100,"output_tokens":10}}' "$model"
    else
      printf '{"model":"%s","answers":{"%s":{"type":"noul","noul":0.9}},"usage":{"input_tokens":100,"output_tokens":10}}' "$model" "$qid"
    fi
    ;;
  free-500)
    if [ "$model" = "jev-1.13-free" ]; then
      echo "error: jev HTTP 500: internal" >&2
      exit 1
    fi
    printf '{"model":"%s","answers":{"route":{"type":"choice","choice":"model-a","probabilities":{"model-a":0.9},"confidence":0.85}},"usage":{"input_tokens":100,"output_tokens":10}}' "$model"
    ;;
  route-other)
    printf '{"model":"%s","answers":{"route":{"type":"choice","choice":"other","probabilities":{"model-a":0.1,"model-b":0.1,"other":0.8},"confidence":0.8}},"usage":{"input_tokens":100,"output_tokens":10}}' "$model"
    ;;
  route-low-conf)
    printf '{"model":"%s","answers":{"route":{"type":"choice","choice":"model-a","probabilities":{"model-a":0.6,"model-b":0.4},"confidence":0.3}},"usage":{"input_tokens":100,"output_tokens":10}}' "$model"
    ;;
  *)
    echo "error: jev HTTP 500: internal" >&2
    exit 1
    ;;
esac
NODE
chmod +x "$FAKEBIN/node"

export PATH="$FAKEBIN:$PATH"
export OPENCODE_ZEN_KEY="test-key-never-committed"

# shellcheck source=bin/fm-jev-lib.sh
. "$BIN/fm-jev-lib.sh"

# 1. Lib: missing key is fail-closed.
if (unset OPENCODE_ZEN_KEY; fm_jev_call --state s --questions '{"a":{"type":"noul","instructions":"x?"}}' >/dev/null 2>&1); then
  bad "missing key should fail"
else
  ok "missing key fails closed"
fi

# 2. Lib: free-ok returns a parseable answer.
export FM_JEV_FAKE_MODE=free-ok
if out=$(fm_jev_call --state "task text" --questions '{"a":{"type":"noul","instructions":"x?"}}' 2>/dev/null) &&
  [ "$(fm_jev_answer_field "$out" a noul)" = "0.9" ]; then
  ok "noul call returns 0.9"
else
  bad "noul call failed: [$out]"
fi
unset FM_JEV_FAKE_MODE

# 3. Lib: free-500 falls back to paid.
export FM_JEV_FAKE_MODE=free-500
if out=$(fm_jev_call --state "task text" --questions '{"route":{"type":"choice","instructions":"pick","criteria":{"model-a":"A","model-b":"B"}}}' 2>/dev/null) &&
  printf '%s' "$out" | grep -q '"model":"jev-1.13"'; then
  ok "paid fallback on free 500"
else
  bad "paid fallback failed: [$out]"
fi
unset FM_JEV_FAKE_MODE
# 4. Lib: all-500 fails closed, prints no answer.
export FM_JEV_FAKE_MODE=all-500
if fm_jev_call --state s --questions '{"a":{"type":"noul","instructions":"x?"}}' >/dev/null 2>&1; then
  bad "all-500 should fail"
else
  ok "all-500 fails closed"
fi
unset FM_JEV_FAKE_MODE
# 5. Route script: picks Jev winner from the candidate list.
export FM_JEV_FAKE_MODE=free-ok
if [ "$("$BIN/fm-jev-route.sh" --candidates '["model-a","model-b"]' --task "fix a typo" 2>/dev/null)" = "model-b" ]; then
  ok "route script picks model-b"
else
  bad "route script failed"
fi
unset FM_JEV_FAKE_MODE

# 6. Route script: single candidate is a usage error.
if "$BIN/fm-jev-route.sh" --candidates '["only"]' --task "x" >/dev/null 2>&1; then
  bad "single candidate should fail"
else
  ok "single candidate rejected"
fi

# 7. Route script: Jev outage prints none + exit 1.
export FM_JEV_FAKE_MODE=all-500
out=$("$BIN/fm-jev-route.sh" --candidates '["model-a","model-b"]' --task "x" 2>/dev/null)
rc=$?
if [ "$out" = "none" ] && [ "$rc" -ne 0 ]; then
  ok "route outage prints none"
else
  bad "route outage should print none (got [$out] rc=$rc)"
fi
unset FM_JEV_FAKE_MODE
# 8. Review gate: noul 0.9 >= 0.5 prints review.
export FM_JEV_FAKE_MODE=free-ok
if [ "$("$BIN/fm-jev-review-gate.sh" --task "delete the database" 2>/dev/null)" = "review" ]; then
  ok "review gate prints review"
else
  bad "review gate failed"
fi
unset FM_JEV_FAKE_MODE
# 9. Review gate: outage prints review (fail-closed, never auto).
export FM_JEV_FAKE_MODE=all-500
out=$("$BIN/fm-jev-review-gate.sh" --task "x" 2>/dev/null)
if [ "$out" = "review" ]; then
  ok "review outage fails closed to review"
else
  bad "review outage should print review (got [$out])"
fi
unset FM_JEV_FAKE_MODE
# 10. Answer-field: missing field is an error, not an empty string.
if fm_jev_answer_field '{"answers":{}}' a noul >/dev/null 2>&1; then
  bad "missing field should fail"
else
  ok "missing field fails"
fi

# 11. Route script: Jev answers 'other' -> none + exit 1.
export FM_JEV_FAKE_MODE=route-other
out=$("$BIN/fm-jev-route.sh" --candidates '["model-a","model-b"]' --task "x" 2>/dev/null)
rc=$?
if [ "$out" = "none" ] && [ "$rc" -ne 0 ]; then
  ok "route 'other' prints none"
else
  bad "route 'other' should print none (got [$out] rc=$rc)"
fi
unset FM_JEV_FAKE_MODE
# 12. Route script: low confidence (0.3) -> none + exit 1.
export FM_JEV_FAKE_MODE=route-low-conf
out=$("$BIN/fm-jev-route.sh" --candidates '["model-a","model-b"]' --task "x" 2>/dev/null)
rc=$?
if [ "$out" = "none" ] && [ "$rc" -ne 0 ]; then
  ok "route low-confidence prints none"
else
  bad "route low-confidence should print none (got [$out] rc=$rc)"
fi
unset FM_JEV_FAKE_MODE
# 13. Route script: --notes that are not an object -> exit 2.
if "$BIN/fm-jev-route.sh" --candidates '["model-a","model-b"]' --task "x" --notes '["not","an","object"]' >/dev/null 2>&1; then
  bad "non-object --notes should fail with exit 2"
else
  rc=$?
  if [ "$rc" -eq 2 ]; then
    ok "non-object --notes exits 2"
  else
    bad "non-object --notes should exit 2 (got $rc)"
  fi
fi
# 14. Lib: .env fallback supplies the key when the env var is unset (no network).
ENVROOT=$(mktemp -d "${TMPDIR:-/tmp}/fm-jev-env.XXXXXX")
printf 'OPENCODE_ZEN_KEY=fake-env-file-key-never-committed\n' > "$ENVROOT/.env"
export FM_JEV_FAKE_MODE=free-ok
if (unset OPENCODE_ZEN_KEY; FM_ROOT="$ENVROOT" fm_jev_call --state s --questions '{"a":{"type":"noul","instructions":"x?"}}' >/dev/null 2>&1); then
  ok ".env fallback supplies key"
else
  bad ".env fallback should supply key"
fi
unset FM_JEV_FAKE_MODE
rm -rf "$ENVROOT"
printf "%s
" "--- fm-jev: $PASS passed, $FAIL failed ---"
[ "$FAIL" -eq 0 ]
