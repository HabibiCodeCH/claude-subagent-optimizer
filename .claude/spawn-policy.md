# Subagent Spawn Policy

Consulted by the orchestrator before every Agent tool call. Phase 1: static reference,
consulted manually. See `subagent-spawn-optimizer-spec.md` for the full spec and later phases.

## 1. Task buckets

Classify the delegation request into one bucket using cheap heuristics (keyword/shape
matching on the prompt — no separate classifier call):

| Bucket | Signal |
|---|---|
| Read-only lookup | "find", "where is", "grep for", single symbol/file target |
| Multi-step investigation | Open-ended, spans files/sources, "how does X work", "audit" |
| Code review / consistency audit | "review", "check consistency", diff/PR-shaped |
| Write/edit implementation | Task will produce or mutate files |
| Verification / test-running | "run tests", "confirm it works", "does this pass" |

## 2. Model fit table

| Bucket | Default model | Escalate to | Why |
|---|---|---|---|
| Read-only lookup | Haiku | Sonnet | mechanical search, no judgment |
| Code review / audit | Sonnet | Opus | needs judgment, rarely needs top tier |
| Multi-step investigation | Sonnet | Opus | depends on ambiguity |
| Write/edit implementation | Sonnet | Opus | matches current agent defaults (Explore/Plan use Sonnet-class) |
| Verification / test-running | Haiku | Sonnet | mechanical execution + pass/fail read |
| High-stakes / security / architecture | Opus | — | correctness matters more than cost |

Escalate one tier when: the task is ambiguous, spans unfamiliar territory, or a prior
attempt at the same bucket needed a retry.

## 3. Tool allowlist by bucket

| Bucket | Tools | subagent_type |
|---|---|---|
| Read-only lookup | `Glob, Grep, Read` | `spawn-read-lookup` |
| Multi-step investigation | `Glob, Grep, Read, WebFetch, WebSearch` | `Explore` (close enough — no dedicated agent, avoids duplication) |
| Code review / audit | `Glob, Grep, Read, Bash` (read-only bash: git diff/log/show) | `spawn-review` |
| Write/edit implementation | `Glob, Grep, Read, Edit, Write, Bash` | `spawn-write` |
| Verification / test-running | `Bash, Read` | `spawn-verify` |

`spawn-read-lookup`, `spawn-review`, `spawn-write`, `spawn-verify` are defined in
`.claude/agents/`. Two of the rules above (no `worktree` isolation on read-only
types; flag full-tool-access types on lookup-shaped prompts) are hook-enforced —
see `.claude/hooks/spawn-policy-check.sh`, wired via `.claude/settings.json`.

Default to the narrowest list above; add a tool only when the specific task
demonstrably needs it (e.g. `NotebookEdit` for notebook edits).

## 4. Budget constraints

| Bucket | max_turns | isolation |
|---|---|---|
| Read-only lookup | low (~5) | none |
| Multi-step investigation | medium (~15) | none |
| Code review / audit | medium (~15) | none |
| Write/edit implementation | medium-high (~20) | `worktree` |
| Verification / test-running | low-medium (~8) | none unless it mutates state |

Use `isolation: worktree` only when the task mutates repo files; skip it for
pure lookups, reviews, and read-only verification.

## 5. Reuse-before-spawn check

Before spawning, check for a running or recently-completed agent on the same topic
and continue it via `SendMessage` instead of cold-starting. A cold restart re-derives
context, which is the expensive part of any spawn — this check is mandatory, not optional.

## 6. Explainability

Every spawn decision should carry a one-line rationale, e.g.:

> read-only lookup → Haiku + Glob/Grep/Read, no isolation

This is advisory in phase 1 — the orchestrator can override, but the rationale line
should still be stated so the choice is auditable.
