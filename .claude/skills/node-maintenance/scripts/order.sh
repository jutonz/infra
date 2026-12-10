#!/usr/bin/env bash
set -uo pipefail

vip=192.168.1.21

on() {
  local host=$1
  shift
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 "root@$host" "$@"
}

if ! pods=$(kubectl get pods -A --request-timeout=10s \
  -o jsonpath='{range .items[*]}{.spec.nodeName}{"|"}{.spec.volumes[*].persistentVolumeClaim.claimName}{"\n"}{end}'); then
  echo "FAIL: kubectl cannot reach the API"
  exit 1
fi
stateful_pod_nodes=$(awk -F'|' '$1 != "" && $2 != "" { print $1 }' <<<"$pods")

for node in "$@"; do
  holds_vip=0
  if on "$node" "ip -4 addr | grep -qF '$vip/'"; then holds_vip=1; fi
  # k3s serves etcd metrics on 127.0.0.1:2381 on each server node.
  leader=$(on "$node" "curl -s --max-time 5 127.0.0.1:2381/metrics" |
    awk '$1 == "etcd_server_is_leader" { print $2 }')
  stateful=$(grep -cx "$node" <<<"$stateful_pod_nodes")
  echo "${holds_vip} ${leader:-0} ${stateful} ${node}"
done |
  sort -k1,1n -k2,2n -k3,3n |
  awk '{ printf "%s vip=%s etcd_leader=%s stateful_pods=%s\n", $4, $1, $2, $3 }'
