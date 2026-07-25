# Spec: Subagent Spawn Optimizer

## Problem

Every subagent spawn (Claude Code's Task/Agent tool) starts cold — no memory of the parent conversation — and re-derives context from scratch. Today the orchestrator picks a `subagent_type` and, optionally, a `model` override by judgment call. In practice this tends toward over-provisioning: a capable model where a cheap one would do, full tool access (`*`) where three tools would do, no cap on turns or output length. At the scale of a long session with many spawns, this is the single biggest lever on token spend that isn't already being pulled.

## Goal

A pre-spawn decision layer that, given a delegation request, outputs the cheapest configuration (model, tool allowlist, turn/output cap, isolation mode) that still meets the task's success bar — and a one-line rationale so the choice is auditable.

## Non-goals

- Not a runtime token-metering or billing dashboard (could follow as v2).
- Not a change to model weights, routing infra, or pricing.
- Not a rewrite of how subagents reason once spawned — this only shapes the spawn call itself.

## Users

- Primary: the orchestrating Claude, consulted automatically before every Agent tool call.
- Secondary: Nicolas, who can see/override the recommendation and adjust the policy.

## Core capabilities

**1. Task classifier.** Bucket the delegation request along a small set of axes using cheap heuristics (keyword/shape matching on the prompt — not a separate LLM call, since that would itself burn tokens):
- read-only lookup (find a file, grep a symbol, answer "where is X")
- multi-step research/investigation (open-ended, spans files/sources)
- code review / consistency audit
- write/edit task (produces or mutates files)
- verification / test-running

**2. Model fit table.** Map each bucket to the cheapest model tier that reliably succeeds at it:

| Bucket | Default model | Escalate to | Why |
|---|---|---|---|
| Read-only lookup | Haiku | Sonnet | mechanical search, no judgment |
| Code review / audit | Sonnet | Opus | needs judgment, rarely needs top tier |
| Multi-step investigation | Sonnet | Opus | depends on ambiguity |
| Write/edit implementation | Sonnet | Opus | matches current agent defaults (Explore/Plan use Sonnet-class) |
| High-stakes / security / architecture | Opus | — | correctness matters more than cost |

Table should live in a project policy file (e.g. `.claude/spawn-policy.md`) so it's editable without touching tool code.

**3. Tool scoping.** Derive a minimal allowlist from the bucket instead of defaulting to `*`. A read-only lookup gets `Glob, Grep, Read`; a write task adds `Edit, Write`; only tasks that need to run code get `Bash`. Mirrors what the `Explore` agent already does by design (read-only tools only) — generalize that pattern to every bucket.

**4. Budget constraints.** Set `max_turns` and an output-length ceiling per bucket. Use `isolation: worktree` only when the task mutates files; skip it for pure lookups.

**5. Reuse-before-spawn check.** Before creating a new agent, check for a running or recently-completed agent on the same topic (`TaskList` / session info) and continue it via `SendMessage` instead of cold-starting. This is already called out as best practice for `claude-code-guide`-style agents; generalize it as a mandatory first step for every spawn decision, since a cold restart re-derives context that's the expensive part.

**6. Explainability.** Every recommendation ships a one-line rationale ("read-only lookup → Haiku + Glob/Grep/Read, no isolation") so Nicolas can spot-check and override without needing to reverse-engineer the choice.

**7. Feedback loop (phase 2).** Log actual token usage and whether a spawn needed escalation/retry, keyed by bucket + model. If a bucket consistently needs escalation, adjust its default in the policy file. This turns the table from static into self-correcting, without adding cost to the hot path.

## Interface

Implemented as a Skill consulted by the orchestrator immediately before any Agent tool call. Input: task description, whether the task mutates files, rough scope signal (single file vs whole repo). Output: a structured recommendation (`model`, `tools`, `max_turns`, `isolation`) plus the rationale line. Advisory in phase 1 — the orchestrator can still override; phase 2 can make it a stricter gate if override rates stay low.

## Success metrics

- Average tokens per subagent spawn, trending down.
- Retry/escalation rate stays flat or improves (proof the cheaper defaults aren't causing failures that cost more than they save).
- Override rate — how often the orchestrator ignores the recommendation. High override rate means the policy table is miscalibrated, not that the tool is wrong to have one.

## Open questions

- Should classification be pure heuristic (free but coarser) or a cheap Haiku pre-classify call (costs a little, classifies better)? Start heuristic; only add a classify call if misclassification is visibly causing bad picks.
- Advisory vs enforced: does the orchestrator get to override silently, or does an override require a stated reason (better data for the feedback loop, more friction)?
- Where does the policy file live for multi-project setups — one global default plus per-project overrides, or fully per-project?

## Implementation phases

1. **Static policy** — write `.claude/spawn-policy.md` with the bucket table above; orchestrator consults it manually. No new tooling, ships immediately.
2. **Skill** — wrap the table + classifier + reuse-check into a skill the orchestrator invokes automatically pre-spawn.
3. **Feedback loop** — log outcomes, auto-tune the table.
