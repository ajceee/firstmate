# AgentTeams plan gate

These steps were moved verbatim from `AGENTS.md` section 13, which keeps the gate trigger and the AgentTeams safety prohibitions inline and points here.

AgentTeams plan gate (captain rule, 2026-09-23). Before creating a team or adding/reassigning members:
1. Route every member through `bin/fm-jev-route.sh` with explicit `--notes` for each Claude and Codex candidate (at minimum claude-sonnet, claude-opus, codex gpt-5.6-terra, codex gpt-5.6-sol). If the default confidence returns `none`, retry once with `--min-confidence 0.2`, and record in the plan which picks are confident, low-confidence, or overridden (with the reason). Opus is not the default coder; reserve it for work where Jev picks it or for independent review.
2. Present the plan to the user: members (<= 8 concurrent, sized for maximum safe parallelism by file ownership), model per member with its Jev result, the task DAG, shared-file ownership, and the approval gates. Then stop and wait.
3. Create the team with `approval: "required"` and start only after explicit user approval. `approval: "automatic"` is never used for user-facing projects. Any material change mid-run (new members, model swaps, reassignment) goes back through steps 1-2 before it takes effect.
