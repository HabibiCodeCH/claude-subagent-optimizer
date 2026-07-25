---
name: spawn-optimizer
description: Pre-spawn decision layer for the Agent tool. Invoke this before every Agent/Task tool call to pick the cheapest model, tool allowlist, turn/output cap, and isolation mode that still meets the task's success bar, and to check whether an existing agent can be reused instead of a cold spawn. Use when about to delegate work via the Agent tool — read-only lookups, investigations, code review, write/edit tasks, or verification/test-running.
---

# Spawn Optimizer

Run this every time, right before constructing an Agent tool call. It is advisory:
you can override the recommendation, but state the rationale line either way so the
choice is auditable.

The bucket/model/tool/budget tables live in `.claude/spawn-policy.md` (same repo) —
read that file for the actual values. This skill is the procedure; the policy file
is the data. Tune the policy file, not this skill, when a bucket's defaults are wrong.

## Procedure

1. **Reuse-before-spawn check (mandatory, do this first).**
   Check for a running or recently-completed agent on the same topic in this
   session. If one exists, continue it via `SendMessage` instead of spawning a new
   one — a cold spawn re-derives context, which is the expensive part. Only spawn
   fresh if no reusable agent exists.

2. **Classify the task into a bucket.**
   Use the heuristics in `.claude/spawn-policy.md` §1 (keyword/shape matching —
   do not burn a model call on classification). Buckets: read-only lookup,
   multi-step investigation, code review/audit, write/edit implementation,
   verification/test-running. If the task is high-stakes (security, architecture,
   irreversible action), treat it as its own bucket regardless of shape.

3. **Look up the defaults, and use the bucket's dedicated subagent_type where one exists.**
   From `.claude/spawn-policy.md` §2–4, read off `model`, `tools`, `max_turns`,
   `isolation` for the bucket. Prefer these subagent_types over `general-purpose`/
   `claude` — their tool allowlists are baked into the agent definition, not just
   advisory:
   - Read-only lookup → `spawn-read-lookup` (Haiku, `Glob, Grep, Read`)
   - Multi-step investigation → `Explore` (already read-only-scoped; no dedicated
     bucket agent — a near-duplicate would be redundant)
   - Code review / audit → `spawn-review` (Sonnet, `Glob, Grep, Read, Bash`)
   - Write/edit implementation → `spawn-write` (Sonnet, `Glob, Grep, Read, Edit,
     Write, Bash`)
   - Verification / test-running → `spawn-verify` (Haiku, `Bash, Read`)
   - High-stakes / security / architecture → `general-purpose` or `claude` with
     `model: opus`, since these genuinely need broad access

   `isolation: worktree` only if the task mutates repo files — enforced (not just
   advisory) by `.claude/hooks/spawn-policy-check.sh`, which denies `worktree` on
   any of the read-only subagent types above.

4. **For write/review buckets, point the subagent at `FUNCTIONS.md` if it exists.**
   Check the target repo root for a `FUNCTIONS.md` (codekeel-maintained function/
   class/const inventory, used to catch "this already exists under a different
   name"). If present, add a line to the `spawn-write`/`spawn-review` prompt telling
   the subagent to check it before writing new code — same discipline the user's
   own CLAUDE.md already asks for, just carried into the subagent's prompt instead
   of assumed. Skip this for `spawn-read-lookup`/`spawn-verify`/`Explore` — they
   don't write new code, so it's not relevant.

5. **State the rationale, then spawn.**
   One line, e.g.: `read-only lookup → Haiku + Glob/Grep/Read, no isolation`.
   Then make the Agent tool call with those parameters.

6. **Override path.**
   If you deviate from the policy defaults (e.g. bumping to Opus for a review
   bucket task), say so explicitly in the rationale line and why — this is the
   signal that later tunes the policy file (phase 3 of the spec).

7. **Log the outcome once the spawn completes.**
   `SubagentStop` cannot see token usage (its payload has no usage field, and
   `transcript_path` is internal/unstable) — but the completion notification you
   receive as orchestrator does carry a usage summary (`subagent_tokens`,
   `tool_uses`, `duration_ms`). Once the Agent call finishes, call:

   ```
   .claude/scripts/spawn-log-append.sh \
     --bucket <bucket> --subagent-type <subagent_type> --model <model> \
     --tokens <subagent_tokens> --turns <tool_uses> \
     --escalated <true if model/subagent_type was bumped past the bucket default> \
     --overridden <true if you deviated from the recommended subagent_type> \
     --outcome <success|failure>
   ```

   This appends one line to `.claude/spawn-log.jsonl`. Do this for every spawn,
   not just the ones that went wrong — the escalation/override rates only mean
   something against a full denominator.

## Enforcement vs. advisory

Two rules from the policy are hook-enforced, not just advisory (see
`.claude/hooks/spawn-policy-check.sh`, wired via `.claude/settings.json`):
- `isolation: worktree` on a read-only subagent type is **denied** outright.
- A full-tool-access type (`general-purpose`/`claude`) on a prompt that reads like
  a read-only lookup triggers an **ask** — the user is prompted to confirm or
  switch to `spawn-read-lookup`.

Everything else (bucket classification generally, model tier fit for
review/investigation/write buckets, budget bands) stays advisory-only: full
keyword-based classification into all 5 buckets was judged too fragile to
hard-block on without risking false-positive friction. Follow the procedure above
regardless — the hook is a backstop for the two clearest waste cases, not a
substitute for actually reading the policy.

## When not to apply this

- The user has explicitly named a specific agent type or model to use — respect
  that instead of the bucket default.
- A skill's own agent definition already pins model/tools (e.g. `Explore` is
  already read-only-tools-only) — don't fight an existing, more specific spec.
