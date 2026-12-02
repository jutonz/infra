#!/usr/bin/env bash
set -euo pipefail

node=${1:?usage: upgrade-node.sh <node> <target>}
target=${2:?usage: upgrade-node.sh <node> <target>}
timeout=${TIMEOUT:-600}

ssh "root@$node" "curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=$target sh -s - server" 2>&1 | tail -3

deadline=$((SECONDS + timeout))
while [ "$SECONDS" -lt "$deadline" ]; do
  state=$(kubectl get node "$node" --request-timeout=10s \
    -o jsonpath='{.status.nodeInfo.kubeletVersion} {.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
  echo "$(date +%T) $node ${state:-unreachable}"
  if [ "$state" = "$target True" ]; then
    echo "UPGRADED: $node reports $target and is Ready"
    exit 0
  fi
  sleep 15
done

echo "TIMEOUT: $node did not report $target and Ready within ${timeout}s" >&2
exit 1
