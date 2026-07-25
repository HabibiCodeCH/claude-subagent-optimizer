#!/usr/bin/env bash
# Reads .claude/spawn-log.jsonl and prints a per-bucket summary table (markdown).
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log_file="$script_dir/../spawn-log.jsonl"

if [ ! -f "$log_file" ]; then
  echo "No spawn-log.jsonl yet — nothing logged."
  exit 0
fi

echo "| Bucket | Spawns | Escalation rate | Override rate | Avg tokens | Avg turns |"
echo "|---|---|---|---|---|---|"

jq -s -r '
  group_by(.bucket)[] |
  {
    bucket: .[0].bucket,
    n: length,
    esc: (map(select(.escalated)) | length),
    ovr: (map(select(.overridden)) | length),
    avg_tok: ((map(.tokens) | add) / length | round),
    avg_turns: ((map(.turns_used) | add) / length)
  } |
  "| \(.bucket) | \(.n) | \(.esc)/\(.n) (\((.esc*100/.n)|round)%) | \(.ovr)/\(.n) (\((.ovr*100/.n)|round)%) | \(.avg_tok) | \(.avg_turns) |"
' "$log_file"
