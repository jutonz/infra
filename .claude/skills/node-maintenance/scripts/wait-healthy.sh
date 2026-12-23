#!/usr/bin/env bash
set -uo pipefail

stall_after=900
poll=${WAIT_HEALTHY_POLL:-30}
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)

unhealthy_volumes() {
  kubectl -n longhorn-system get volumes.longhorn.io --request-timeout=10s \
    -o jsonpath='{range .items[*]}{.metadata.name} {.status.state} {.status.robustness}{"\n"}{end}' |
    awk '$2 != "detached" && $3 != "healthy" { print $1 }'
}

rebuild_progress() {
  kubectl -n longhorn-system get engines.longhorn.io --request-timeout=10s \
    -o jsonpath='{range .items[*]}{.spec.volumeName}{range .status.rebuildStatus.*} {.progress}%{end}{"\n"}{end}' |
    awk 'NF > 1'
}

failed_rebuilds() {
  kubectl -n longhorn-system get events --request-timeout=10s \
    --field-selector reason=FailedRebuilding \
    -o jsonpath='{range .items[*]}{.lastTimestamp} {.involvedObject.name} {.message}{"\n"}{end}' |
    awk -v since="$started" '$1 >= since { sub(/-e-[0-9]+$/, "", $2); print }'
}

failed_and_idle() {
  local volumes=$1 progress=$2
  failed_rebuilds | while read -r _ volume message; do
    grep -qxF "$volume" <<<"$volumes" || continue
    grep -q "^$volume " <<<"$progress" && continue
    echo "$volume: $message"
  done | sort -u -t: -k1,1
}

last_state=""
last_change=$SECONDS
previous_failed=""

while :; do
  if ! volumes=$(unhealthy_volumes); then
    sleep "$poll"
    continue
  fi
  if [ -z "$volumes" ]; then
    echo "$(date +%T) every volume is healthy"
    exit 0
  fi

  progress=$(rebuild_progress)
  state="$(grep -c . <<<"$volumes") not healthy; $(paste -sd ';' - <<<"$progress")"
  if [ "$state" != "$last_state" ]; then
    echo "$(date +%T) $state"
    last_state=$state
    last_change=$SECONDS
  fi

  failed=$(failed_and_idle "$volumes" "$progress")
  confirmed=$(comm -12 <(cut -d: -f1 <<<"$previous_failed" | sort) <(cut -d: -f1 <<<"$failed" | sort) | grep .)
  if [ -n "$confirmed" ]; then
    echo "REBUILD FAILED: no rebuild running after a FailedRebuilding event:"
    grep -F -f <(sed 's/$/:/' <<<"$confirmed") <<<"$failed"
    exit 2
  fi
  previous_failed=$failed

  if ((SECONDS - last_change > stall_after)); then
    echo "STALLED: no change for 15 minutes: $state"
    exit 1
  fi
  sleep "$poll"
done
