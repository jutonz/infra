#!/usr/bin/env bash
set -uo pipefail

node=$1
vip_hosts=(cary mini)

# The API can refuse a TLS handshake for a few seconds right after a node
# rejoins the cluster.
retry() {
  for attempt in 1 2 3 4 5; do
    "$@" && return 0
    echo "attempt $attempt failed: $*"
    sleep 10
  done
  return 1
}

retry kubectl uncordon "$node" || exit 1
retry kubectl -n seaweedfs rollout restart deploy/filer || exit 1
retry kubectl -n seaweedfs rollout status deploy/filer --timeout=5m || exit 1

if [[ " ${vip_hosts[*]} " == *" $node "* ]]; then
  retry ssh -n -o BatchMode=yes "root@$node" systemctl start keepalived || exit 1
fi

for host in "${vip_hosts[@]}"; do
  state=$(ssh -n -o BatchMode=yes "root@$host" systemctl is-active keepalived)
  echo "keepalived on $host: $state"
  [ "$state" = active ] || exit 1
done
