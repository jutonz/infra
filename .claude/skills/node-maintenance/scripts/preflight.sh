#!/usr/bin/env bash
set -uo pipefail

node=$1
vip=192.168.1.21
all_nodes=(cary mini littlebox)
vip_hosts=(cary mini)
failed=0

fail() {
  echo "FAIL: $*"
  failed=1
}

is_vip_host() {
  [[ " ${vip_hosts[*]} " == *" $1 "* ]]
}

other_vip_host() {
  for host in "${vip_hosts[@]}"; do
    if [ "$host" != "$node" ]; then echo "$host"; fi
  done
}

on() {
  local host=$1
  shift
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 "root@$host" "$@"
}

if ! nodes=$(kubectl get nodes --no-headers --request-timeout=10s); then
  echo "FAIL: kubectl cannot reach the API"
  exit 1
fi

node_line=$(awk -v n="$node" '$1 == n' <<<"$nodes")
if [ -z "$node_line" ]; then
  echo "FAIL: $node is not in kubectl get nodes"
  exit 1
fi

echo "state: $node is $(awk '{print $2}' <<<"$node_line")"
if is_vip_host "$node"; then
  echo "state: keepalived on $node is $(on "$node" systemctl is-active keepalived)"
fi

for host in "${all_nodes[@]}"; do
  on "$host" true || fail "ssh root@$host failed (is the SSH agent locked?)"
done

while read -r name status _; do
  [ "$name" = "$node" ] && continue
  [ "${status%%,*}" = Ready ] || fail "$name is $status"
  [ "$(on "$name" k3s kubectl get --raw /readyz/etcd 2>&1)" = ok ] ||
    fail "etcd is not ready on $name"
done <<<"$nodes"

if ! volumes=$(kubectl -n longhorn-system get volumes.longhorn.io --request-timeout=10s \
  -o jsonpath='{range .items[*]}{.metadata.name} {.status.state} {.status.robustness}{"\n"}{end}'); then
  fail "cannot read Longhorn volumes"
else
  unhealthy=$(awk '$2 != "detached" && $3 != "healthy" { print $1 }' <<<"$volumes")
  [ -z "$unhealthy" ] || fail "volumes not healthy: $(paste -sd ' ' - <<<"$unhealthy")"
fi

if is_vip_host "$node"; then
  other=$(other_vip_host)
  [ "$(on "$other" systemctl is-active keepalived)" = active ] ||
    fail "keepalived is not active on $other"
fi

if ((failed)); then
  exit 1
fi

for host in "${vip_hosts[@]}"; do
  if on "$host" "ip -4 addr | grep -qF '$vip/'"; then echo "vip: on $host"; fi
done

pods=$(kubectl get pods -A --field-selector "spec.nodeName=$node" --no-headers \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name)
echo "pods that move:"
awk '$1 != "longhorn-system" && $1 != "kube-system" { print "  " $1 "/" $2 }' <<<"$pods"
echo "  + $(awk '$1 == "longhorn-system" || $1 == "kube-system"' <<<"$pods" | grep -c .) longhorn-system/kube-system pods"

if [ "$node" = mini ]; then
  echo "psql: down until mini returns"
fi
