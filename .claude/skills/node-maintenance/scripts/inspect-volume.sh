#!/usr/bin/env bash
set -uo pipefail

volume=${1:?usage: inspect-volume.sh <pvc-name>}
ns=longhorn-system

echo "== volume"
kubectl -n $ns get volumes.longhorn.io "$volume" -o jsonpath='state={.status.state} robustness={.status.robustness} node={.status.currentNodeID} replicas={.spec.numberOfReplicas} size={.spec.size}{"\n"}{range .status.conditions[?(@.status=="True")]}condition {.type}: {.reason} {.message}{"\n"}{end}'

echo "== replicas"
kubectl -n $ns get replicas.longhorn.io -l longhornvolume="$volume" \
  -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState,FAILED:.spec.failedAt,HEALTHY:.spec.healthyAt,DATADIR:.spec.dataDirectoryName

echo "== engine"
kubectl -n $ns get engines.longhorn.io -l longhornvolume="$volume" \
  -o jsonpath='{range .items[*]}modes={.status.replicaModeMap}{"\n"}rebuild={.status.rebuildStatus}{"\n"}purge={.status.purgeStatus}{"\n"}{end}'

echo "== last 3 FailedRebuilding events"
kubectl -n $ns get events --field-selector reason=FailedRebuilding --sort-by=.lastTimestamp \
  -o jsonpath='{range .items[*]}{.involvedObject.name} {.lastTimestamp} x{.count}: {.message}{"\n"}{end}' |
  grep -F "$volume-e-" | tail -3

echo "== events, last 10"
kubectl -n $ns get events --sort-by=.lastTimestamp \
  -o custom-columns=TIME:.lastTimestamp,TYPE:.type,REASON:.reason,OBJECT:.involvedObject.name |
  grep -F "$volume" | tail -10

kubectl -n $ns get replicas.longhorn.io -l longhornvolume="$volume" \
  -o jsonpath='{range .items[?(@.spec.healthyAt=="")]}{.metadata.name} {.spec.nodeID} {.spec.dataDirectoryName}{"\n"}{end}' |
  while read -r replica node datadir; do
    manager=$(kubectl -n $ns get pods -l longhorn.io/component=instance-manager \
      --field-selector spec.nodeName="$node" -o jsonpath='{.items[0].metadata.name}')
    echo "== $replica on $node: instance-manager $manager, errors in the last 30m"
    kubectl -n $ns logs "$manager" --since=30m | grep -F "$volume" | grep -E 'level=(error|warning)' | tail -10 | cut -c1-400
    echo "== $replica on $node: data directory $datadir"
    ssh -o BatchMode=yes "root@$node" "ls -la /var/lib/longhorn/replicas/$datadir; cat /var/lib/longhorn/replicas/$datadir/volume.meta" </dev/null
    echo
  done
