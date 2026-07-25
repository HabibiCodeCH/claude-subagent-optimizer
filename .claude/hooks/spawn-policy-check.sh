#!/usr/bin/env bash
# PreToolUse hook (Agent matcher): enforce the two hard-checkable rules from
# spawn-policy.md — everything else there (model/tool fit per bucket) stays
# advisory via the spawn-optimizer skill, since full 5-bucket classification
# from keywords alone is too fragile to hard-block on.
set -euo pipefail

input=$(cat)

subagent_type=$(jq -r '.tool_input.subagent_type // empty' <<< "$input")
model=$(jq -r '.tool_input.model // empty' <<< "$input")
isolation=$(jq -r '.tool_input.isolation // empty' <<< "$input")
description=$(jq -r '.tool_input.description // empty' <<< "$input")
prompt=$(jq -r '.tool_input.prompt // empty' <<< "$input")
text="$description $prompt"

readonly_types='^(Explore|spawn-read-lookup|spawn-verify|spawn-review)$'
generic_types='^(general-purpose|claude)$'
lookup_pattern='(find the file|where is|grep for|locate the|which file (defines|has|contains))'

# Rule 1 (deny): worktree isolation on a subagent type that never mutates files —
# pure overhead per spawn-policy.md §4 ("isolation only if the task mutates files").
if [ "$isolation" = "worktree" ] && echo "$subagent_type" | grep -Eq "$readonly_types"; then
  jq -n --arg reason "spawn-policy: '$subagent_type' doesn't mutate files, so isolation: worktree is pure overhead. Drop isolation, or use spawn-write/general-purpose if this task does mutate files." '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
fi

# Rule 2 (ask): a full-tool-access type used on a prompt that reads like a
# mechanical read-only lookup — the biggest over-provisioning case per
# spawn-policy.md §2/§3 (capable model / broad tools where cheap+narrow would do).
if echo "$subagent_type" | grep -Eq "$generic_types" && echo "$text" | grep -Eiq "$lookup_pattern"; then
  if [ "$model" = "opus" ]; then
    reason="spawn-policy: this reads like a read-only lookup (policy default: Haiku + Glob/Grep/Read). '$subagent_type' + Opus is likely over-provisioned on both axes. Confirm, or switch to spawn-read-lookup."
  else
    reason="spawn-policy: this reads like a read-only lookup. '$subagent_type' has full tool access (*); spawn-read-lookup (Glob/Grep/Read only) fits the policy better. Confirm, or switch."
  fi
  jq -n --arg reason "$reason" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "ask",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
fi

exit 0
