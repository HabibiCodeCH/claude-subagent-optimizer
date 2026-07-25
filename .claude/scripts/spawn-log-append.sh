#!/usr/bin/env bash
# Appends one spawn-outcome record to .claude/spawn-log.jsonl.
#
# Call this yourself (as the orchestrator) right after an Agent call completes —
# SubagentStop can't see token usage (confirmed: its payload has no usage field,
# and transcript_path is internal/unstable). The numbers this script logs come
# from the usage summary attached to the completion notification you receive
# (subagent_tokens, tool_uses, duration_ms), not from a hook.
#
# No file locking: each append is one short `echo >>` write, which POSIX
# guarantees is atomic (single write() call, O_APPEND-positioned) — safe even if
# two spawns finish close together, without needing flock (not present on macOS).
set -euo pipefail

usage() {
  echo "Usage: spawn-log-append.sh --bucket B --subagent-type T --model M --tokens N \\
         [--turns N] [--escalated true|false] [--overridden true|false] --outcome success|failure" >&2
  exit 1
}

bucket="" subagent_type="" model="" tokens="" turns=0 escalated="false" overridden="false" outcome=""

while [ $# -gt 0 ]; do
  case "$1" in
    --bucket) bucket="$2"; shift 2 ;;
    --subagent-type) subagent_type="$2"; shift 2 ;;
    --model) model="$2"; shift 2 ;;
    --tokens) tokens="$2"; shift 2 ;;
    --turns) turns="$2"; shift 2 ;;
    --escalated) escalated="$2"; shift 2 ;;
    --overridden) overridden="$2"; shift 2 ;;
    --outcome) outcome="$2"; shift 2 ;;
    *) usage ;;
  esac
done

[ -z "$bucket" ] && usage
[ -z "$subagent_type" ] && usage
[ -z "$model" ] && usage
[ -z "$tokens" ] && usage
[ -z "$outcome" ] && usage

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log_file="$script_dir/../spawn-log.jsonl"

line=$(jq -nc \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg bucket "$bucket" \
  --arg subagent_type "$subagent_type" \
  --arg model "$model" \
  --argjson tokens "$tokens" \
  --argjson turns "$turns" \
  --argjson escalated "$escalated" \
  --argjson overridden "$overridden" \
  --arg outcome "$outcome" \
  '{ts:$ts,bucket:$bucket,subagent_type:$subagent_type,model:$model,tokens:$tokens,turns_used:$turns,escalated:$escalated,overridden:$overridden,outcome:$outcome}')

echo "$line" >> "$log_file"
