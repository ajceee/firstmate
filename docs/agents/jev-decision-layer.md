# Jev decision layer

This detail was moved verbatim from `AGENTS.md` section 13 ("Jev decision layer"), which keeps the always-applicable consult-Jev-first rule inline and points here.
The compact model reference is `docs/jev-reference.md`.

Jev is a decision-only model (TypeSafe System One), never a chat model: it judges/chooses/scores among options the caller defines via `POST /v1/systemone {model, state, questions}`. Full usage: [`docs/jev-reference.md`](../jev-reference.md). Auth is env-only (`OPENCODE_ZEN_KEY`, OpenCode Zen key, never committed); model order is fixed to `jev-1.13-free` then paid `jev-1.13` fallback.

Use Jev wherever a bounded decision is cheaper/faster than reasoning it out in a chat model: routing tie-breaks between quota-eligible candidates, review/auto gates on uncertain or consequential work, per-passage relevance in RAG reranking, and candidate-pick steps in structured extraction. Batched questions are evaluated independently; sequence dependent decisions in code. Every Jev call is fail-closed: missing key, network error, or non-200 keeps the caller's own default (route stays on the existing preference order, review gate resolves to `review`, outage prints `none`) and never fabricates an answer.

`bin/fm-jev-lib.sh` owns `fm_jev_call` (free-then-paid, Node `fetch`) and `fm_jev_answer_field`; `bin/fm-jev-route.sh` owns one routing tie-break (`--candidates` JSON array, min 2, prints winner or `none`); `bin/fm-jev-review-gate.sh` owns one review gate (`--task`, `--threshold` default 0.5, prints `review`/`auto`). `tests/fm-jev.test.sh` covers all three fully offline with a stubbed `node`.
