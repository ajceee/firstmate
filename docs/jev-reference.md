# Jev — System One Decision Model (compact reference)

> Compiled 2026-09-22 from the full jev101.com EN guide set (16 guides, reviewed 2026-09-19 there),
> the official TypeSafe API reference (`docs.typesafe.ai/api`), Models page (`docs.typesafe.ai/models`),
> the OpenCode Zen endpoints table (`opencode.ai/docs/zen`), and one verified live call
> (`jev-1.13-free` via OpenCode Zen returned `{"is_urgent":{"noul":0.96}}`).
> jev101.com is a third-party teaching site, NOT affiliated with TypeSafe.
> TypeSafe docs are authoritative when they conflict with jev101.

## 1. What Jev is (and is not)

- Jev (TypeSafe) is a **decision model**, not a chat model. It judges, chooses, and scores
  among options YOU define; it never writes prose, replies, refunds, or takes actions.
- Mental model: **code owns facts/permissions/actions, search owns candidates,
  Jev owns the choice in the middle, a chat model (or human) owns the words.**
- Flow: app gathers authorized evidence -> Jev returns typed answer(s) -> **code validates,
  authorizes, and executes** (possibly after human review).
- Jev is NOT for: free writing/chat/code, exact math/money/dates (use code),
  raw images/audio/video (text input only; preprocess OCR/transcripts first into `state`).
- No fine-tuning/LoRA per customer. Same weights for everyone (RLCD-trained for calibrated
  decisions). You adapt via `state` + per-question `instructions`/`criteria`, never via weights.

## 2. Endpoints and auth (3 different doors — do not mix)

| Channel | Base | Endpoint | Auth | Models |
|---|---|---|---|---|
| TypeSafe direct | `https://api.typesafe.ai` | `POST /v1/systemone` | `Authorization: Bearer $TYPESAFE_API_KEY` | `jev-latest` (default SDK), `jev-preview`, pinned `jev-1.13.0` |
| OpenCode Zen | `https://opencode.ai/zen` | `POST /v1/systemone` | `Authorization: Bearer $OPENCODE_API_KEY` | `jev-1.13` (paid), `jev-1.13-free` (limited-time free) |
| n8n HTTP node | `https://api.typesafe.ai/v1/systemone` | same | Header Auth credential, JSON body, JSON response | `jev-1.13.0` in the example |

- OpenCode model config uses `opencode/<model-id>` (e.g. `opencode/gpt-5.5`).
- OpenRouter / Cloudflare / Vercel AI Gateway also serve Jev (see cost guide links).
- **Jev is NOT a DSH/agent chat model.** Sending it to `/chat/completions` (what the
  `opencode2dsh` DSH plugin does for every non-Responses ID) yields
  `500 {"type":"error","message":"Internal server error"}`. Call `/v1/systemone` from
  scripts (Node `fetch` works in this env; Git-Bash curl / Python / PowerShell TLS fails
  here with untrusted-root errors).

## 3. Request shape

```json
{
  "model": "jev-1.13-free",
  "state": "My payments have failed for three days and I am losing sales. Please help now.",
  "questions": {
    "is_urgent": { "type": "noul", "instructions": "Does this request require urgent attention?" },
    "department": { "type": "choice", "instructions": "Which team should handle this?",
      "criteria": { "billing": "Payments, invoicing, refunds", "technical": "Bugs, outages, integrations",
                     "sales": "Pricing, upgrades, new accounts", "other": "Unclear or another topic" } },
    "frustration": { "type": "score", "instructions": "How frustrated is the customer?",
      "criteria": ["Calm", "Frustrated", "Very angry"] }
  }
}
```

- `state` (required): string | object | array — the evidence. Keep it minimal and relevant;
  NEVER dump a whole CRM. Missing info stays missing (don't let it become an assumed fact).
- `model` (required): `jev-latest` / `jev-preview` / `jev-1.13.0` (TypeSafe),
  `jev-1.13` / `jev-1.13-free` (Zen).
- `questions` (required): map of id -> typed question. **IDs are your keys, not sent to the
  model, answers echo under the same IDs.** Multiple questions in one call are evaluated
  **independently / in parallel** against the same state — batching is NOT chained reasoning.
  Dependent decisions need a second call with the validated first result passed explicitly.
- `instructions`: string | object | array. Long questions can be structured
  (`{question, <data fields>}` with backtick refs) — see "use structure in the questions".
- Limits: max **255 options** per Choice, **2–10 levels** per Score.

## 4. The three primitives

| Need | Type | Returns | Notes |
|---|---|---|---|
| Yes/no | `noul` | `noul` 0..1 (P(yes)) | Optional `criteria: {true, false}` glosses. **No `confidence` field, no built-in "unknown".** Review logic is yours. |
| Pick one | `choice` | `choice` + `probabilities` (sum=1) + `confidence` | `criteria` map option->rubric (or null). Always add an `other` escape hatch; spell out include/exclude per confusing category. |
| Rate it | `score` | `score` (probability-weighted, may be fractional, e.g. 1.05) + `legend` + `probabilities` + `confidence` | `criteria` = ordered level array. Fractional = position on YOUR scale, not a %. Never `score*100` as accuracy. Describe levels ("unaffected / degraded w/ workaround / blocked"), not bare 1–10; split compound axes into separate questions. |

Response also carries `model` (the versioned ID that answered — log it; aliases move) and
`usage: {input_tokens, output_tokens}`.

## 5. Probability vs confidence vs accuracy — keep separate

- **Answer probability**: per-answer model signal (`noul`, or per-option/per-level entries).
- **Confidence** (choice/score only): derived from the distribution's shape (peaked = high).
- **Observed accuracy**: only from YOUR labeled data. Never readable from one response.
- Tune thresholds empirically: define unacceptable errors + costs, tune on labeled dev set,
  report coverage + error-among-accepted on a separate test set (class recall / confusion
  matrix for imbalance). Higher thresholds cut auto-handling, never eliminate error.

## 6. How to write good state + questions (the core skill)

1. One bounded question per decision; state = exactly the evidence that question needs.
2. Three checks per question: **exclusivity** (multi-intent? define priority / detect /
   review), **fallback** (`other` / `insufficient_evidence` + code branch), **testability**
   (could a human label it? define "urgent"/"high quality" first).
3. For Choice: include `other`; for Score: describe each level operationally.
4. Batch independent questions freely; sequence dependent ones in code.
5. Version everything: model ID, instructions/criteria text, state builder. Log per decision.
6. Chinese / mixed-language: keep source abbreviations/context, don't assume EN translation
   helps — A/B it on a held-out set; English is currently strongest per TypeSafe.

## 7. Recipes (4 proven patterns)

1. **Support routing**: email -> choice{shipping,refund,billing,other} -> code validates label
   + confidence + permissions -> human confirms -> (later) ticket update. Start read-only.
   Confidence is NOT refund authorization; enforce ownership/limits/eligibility/idempotency in code.
2. **RAG reranking**: retriever (with ACLs first) -> per-passage noul "contains info needed?"
   (or Score rubric) -> code maps stable IDs back, sorts, truncates -> generator answers with
   citations. Relevance != claim support; missing evidence != license to invent.
3. **n8n**: Manual Trigger + fixed sample -> HTTP Request node (POST, Header Auth, JSON) ->
   Switch/If on `answers.<id>.choice` + `confidence`. Errors/unknown/low-conf -> review record.
   Never send replies first; keep keys in credentials, never in exported JSON/frontend.
4. **Structured extraction**: parser finds candidates w/ source spans -> Choice picks the one
   matching the definition (or `none: insufficient evidence`) -> code parses/validates math,
   year, timezone. Chosen value must trace to source text.

## 8. Reliability: cost, latency, prod gates, troubleshooting

- **Cost**: input-only billing. TypeSafe list (2026-09-19 snapshot, confirm live):
  `$0.042 / 1M input tokens` ($42/Btok), output free. Zen `jev-1.13` same input price;
  `jev-1.13-free` free (limited time). Formula: `calls * input_tokens/call / 1e6 * rate`.
  State + question text + option descriptions + retries all count; batching shares state but
  isn't free. Excludes OCR/search/gen-models/infra/review labor.
- **Limits**: context 64k/request total (state + all questions); state + longest single
  question <= 32k. Rate limits ~250k tokens/sec, 1200 req/min (TypeSafe, "adjusting
  dynamically" — expect 429s). Accuracy degrades as state grows (see jaggedness doc).
- **Latency**: measure request->response AND input->usable-result; report n, region,
  provider, model, p50/p95. Sequential first, then realistic concurrency.
- **Rollout**: read-only suggestions -> confirmed -> reversible low-impact automation.
  Six gates in code: input ACLs/tenant/min-fields; request secrets/limits/backoff/budget;
  answer validation (types/labels/missing); business authorization (amounts/states/approvals);
  execution record (idempotency/audit); human fallback (owners/queues/stop-switch).
- **HTTP errors**: 401 key/header/provider; 422 JSON/fields/question-type/criteria (read the
  body); 429 limits/concurrency (bounded backoff, honor `retry-after`; SDKs do this, raw
  HTTP must implement it); 529 overloaded (limited retries, review fallback); timeouts
  (network path, never claim an action succeeded). Gateways may rewrap upstream errors.
- **Wrong-but-valid JSON**: check missing evidence, overlapping options, fallback choice,
  implicit requirements, known weak tasks; reproduce with recorded versions.
- **Security**: user content in `state` is untrusted — instructions inside it must never
  alter permissions. Never call from public pages with a long-lived key (CORS workaround);
  use your backend. Support requests: redacted request/response, versions, repro steps, NO keys.

## 9. Glossary (one line each)

TypeSafe = provider. Jev = bounded-decision model. System One = TypeSafe's product term for
this model/interface family (not a cognition claim). State = per-request evidence.
Choice/Score/Noul = pick-one / rate-on-rubric / P(yes) 0..1. Probability = per-answer
signal. Confidence = distribution-derived certainty (choice/score only), not accuracy.
Calibration = mapping signals->thresholds via labeled data. RAG/reranking/guardrail/
fallback as usual; model checks are never the sole security boundary.
Skill = agent instructions (not auth); MCP = tool protocol (server still needs config);
provider/gateway = access channel w/ own auth+pricing+interface.

## Sources

- Guides: https://jev101.com/en/docs/index.html (+ 15 guide pages, §Understand/Build/Reliable/Reference)
- API: https://docs.typesafe.ai/api — Models: https://docs.typesafe.ai/models
- Primitives: /primitives/{noul,choice,score}, /confidence, /concepts/{state,how-to-build-with-system-one},
  /patterns/{fan-out,composite-scoring}, /cookbooks/{classifying_rag_passages,pre_parsed_value_extraction_cookbook,autoresearch_feature_discovery},
  /model-jaggedness/jev-1.13, /introduction/{quickstart,machine-learning-primer}, /sdk, /agent-skill, /legal
- Zen: https://opencode.ai/docs/zen/ — OpenRouter: https://openrouter.ai/typesafe/jev-1.13
  Cloudflare: https://developers.cloudflare.com/ai/models/typesafe/jev/

## 10. Firstmate/DSH operations

- **Auth**: env `OPENCODE_ZEN_KEY` only (OpenCode Zen key). Never commit, log, or persist it. `FM_JEV_ENDPOINT` overrides the endpoint (tests/stubs).
- **Model ladder**: `jev-1.13-free` → paid `jev-1.13`. Any other failure → caller's own default; never a fabricated answer.
- **Transport**: Node `fetch` (curl/Python/PowerShell hit TLS root errors on this machine). Jev is never a DSH chat model: `/chat/completions` returns 500.
- **Shell helpers** (firstmate):
  - `bin/fm-jev-lib.sh`: `fm_jev_call --state --questions [--model] [--timeout]`, `fm_jev_answer_field <resp> <qid> <field>`.
  - `bin/fm-jev-route.sh --candidates '["a","b"]' --task "<text>" [--notes '<json-object>'] [--min-confidence 0.5]` → winner or `none` (exit 1 on outage/other/low-confidence; exit 2 on bad args).
  - `bin/fm-jev-review-gate.sh --task "<text>" [--threshold 0.5]` → `review`/`auto`; outage → `review`.
  - Tests: `bash tests/fm-jev.test.sh` (offline, stubbed `node`).
- **Firstmate integration points**: dispatch tie-breaks in `quota-array-dispatch` (run `bin/fm-jev-route.sh` with `--notes` carrying subscription/api type, reasoning class, and spendPriority for each tied candidate; disclose `Jev tie-break: <winner>` on a winner); review/auto triage on crewmate reports (`bin/fm-jev-review-gate.sh`); choosing which open decision to surface first. All calls are fail-closed: outage, `none`, or low confidence keeps the caller's own default. Jev never overrides quota/health/permission gates.
- **Where to use Jev (all models)**: yes/no gates, pick-one-of-N, rubric scoring, triage/urgency, routing tie-breaks, RAG relevance filters, extraction candidate picks. Not for open-ended generation, and not as the sole security boundary.
