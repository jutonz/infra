---
name: node-maintenance
description: Drain a k3s node, reboot it or hold it for other work, then bring it back and wait for Longhorn to heal.
disable-model-invocation: true
argument-hint: <node>[, <node>...] [--reboot]
---

# Node maintenance

Take one **data node** out of the cluster, do the work, and put it back.
You drive every command. The user owns two decisions: the go after
preflight, and any fix when something breaks.

Arguments: `<node>` is `cary`, `mini`, or `littlebox`, or a list of them
(see **Sequences**). `--reboot` means the
user already chose a reboot and already said go. Treat a misspelling such
as `--reboto` as `--reboot`. With `--reboot`, a passing preflight leads
straight into the drain.

Facts the steps depend on:

- kubectl reaches the API through the VIP `192.168.1.21`. The **VIP hosts**
  are cary and mini, at equal priority, so the VIP stays on whichever host
  holds it; it moves only when that host's keepalived stops. littlebox runs
  no keepalived. If both VIP hosts lose keepalived, kubectl stops working.
- All three nodes run etcd. Two nodes down loses quorum.
- Longhorn has `disable-scheduling-on-cordoned-node: true`, so replicas
  cannot rebuild onto the node until you uncordon it.
- Longhorn has `node-drain-policy: block-if-contains-last-replica`, so a
  drain hangs while the node holds the only healthy replica of a volume.
- psql runs only on mini. It is down while mini is down. That is expected.

Volume health, used in several steps:

```sh
kubectl -n longhorn-system get volumes.longhorn.io \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROBUSTNESS:.status.robustness
```

A volume is **healthy** when it is detached or its robustness is `healthy`.

## Sequences

With a list of nodes, first pick the order:

```sh
.claude/skills/node-maintenance/scripts/order.sh <node> <node>...
```

The script prints the nodes in the order that disrupts the least. The VIP
holder goes last, so the VIP moves once, and each VIP move drops the
reverse tunnel. Next it sorts the etcd leader late, to cause fewer
elections. Last, it sorts by the count of pods with volumes, fewest first,
because the pods evicted from an early node land on nodes that wait their
turn and move again. Use that order and tell the user in one line. Keep the
user's order only when they ask for that order explicitly.

Run steps 1–6 for each node in that order. Start the next node at step 1
only after the previous node's step 6 exits 0.
`--reboot` applies to every node in the list. A stop on any node halts the
sequence, and the remaining nodes wait for the user.

After each node, give one line of status. Give the step 6 final report
once, after the last node.

## 1. Read state

Run the preflight script before you change anything:

```sh
.claude/skills/node-maintenance/scripts/preflight.sh <node>
```

Its `state:` lines show whether the node is cordoned and, on a VIP host,
whether keepalived is active.

If an earlier run stopped partway (node cordoned, or keepalived stopped),
tell the user where it stopped. Offer two paths: **resume** at the matching
step, or **abort** (go to step 5 with no reboot, then step 6).

Done when you know the node's state and the user chose fresh run, resume,
or abort.

## 2. Preflight

The same run of `preflight.sh` checks each gate. It prints `FAIL:` for
each gate that fails, and exits 0 only when every gate passes:

1. `<node>` is in `kubectl get nodes`.
2. Every other node is `Ready`.
3. The apiserver on every other node reports etcd ready (`/readyz/etcd`).
   A node is `Ready` before its etcd member rejoins, and a drain before then
   loses quorum.
4. Every volume is healthy.
5. If `<node>` is a VIP host, keepalived is active on the other VIP host.
6. `ssh -o BatchMode=yes` succeeds on every node. A locked SSH agent fails
   this gate; ask the user to unlock it.

On exit 1, refuse to continue and show the `FAIL:` lines.

On exit 0, the script also prints the report: which host holds the VIP, the
pods that will move, and for mini, that psql goes down until mini returns.
Show the report, and add what happens to the VIP: if `<node>` holds it, the
VIP moves to the other VIP host and stays there.

With `--reboot`, show the report and start step 3 in the same turn.
Without `--reboot`, ask one question: go, and whether to reboot.

Done when every gate passes and you have go, from `--reboot` or from the
user.

## 3. Drain

```sh
ssh root@<node> systemctl stop keepalived   # VIP hosts only
ssh root@<other VIP host> "ip -4 addr | grep -qF '192.168.1.21/'"  # VIP hosts only
kubectl cordon <node>
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data --timeout=10m
```

If the VIP check fails, stop: the other VIP host did not take the VIP, and
kubectl can lose the API in the middle of the drain.

Done when the drain exits 0. On timeout, go to **When something breaks**
with the pods that still block the drain.

## 4. Maintenance

With a reboot, record the boot ID, reboot, and run the wait script in the
background:

```sh
kubectl get node <node> -o jsonpath='{.status.nodeInfo.bootID}'
ssh root@<node> reboot
.claude/skills/node-maintenance/scripts/wait-ready.sh <node> <boot-id>
```

The script exits 0 when the node is `Ready` on a new boot, and exits 1
after 15 minutes.

Without a reboot: tell the user the node is drained, and wait until they
say the work is done.

Done when the node is `Ready` and the work is over.

## 5. Restore

```sh
.claude/skills/node-maintenance/scripts/restore.sh <node>
```

The script uncordons the node, restarts the filer and waits for its
rollout, and starts keepalived on a VIP host. It retries each call, because
the API can refuse requests for a few seconds after a node rejoins.

Restart the filer after every run, even when no seaweedfs pod moved. The
filer holds pod IPs and is slow to notice that a node rebooted; the restart
makes it pick up the current IPs.

Done when `restore.sh` exits 0: the node is uncordoned, the filer rollout
is complete, and keepalived is active on each VIP host. Start step 6 only
after that.

## 6. Heal

Run the wait script in the background:

```sh
.claude/skills/node-maintenance/scripts/wait-healthy.sh
```

It prints the count of volumes that are not healthy and each rebuild's
progress whenever either changes. It exits 0 when every volume is healthy.
It exits 1 when the rebuilds are **stalled**: no change for 15 minutes.
It exits 2 when a rebuild **failed**: a volume has a `FailedRebuilding`
event and no running rebuild on two polls in a row. On exit 1 or 2, go to
**When something breaks**.

Done when every volume is healthy. Report the final state: node Ready and
uncordoned, keepalived active on each VIP host, every volume healthy.

For an abort, run step 5 and then this step.

## When something breaks

A drain timeout, a node that is not `Ready` after 15 minutes, a stalled
rebuild, and a failed rebuild all stop the run. Then:

1. Investigate read-only. For a volume, run
   `.claude/skills/node-maintenance/scripts/inspect-volume.sh <pvc>` first.
   Then use `kubectl describe`, events, and `ssh root@<node> journalctl -b`
   as needed.
2. Search past incidents for the node and symptom with `jt-incident`.
3. Give the user the cause you found and a proposed fix. Change nothing
   until they approve it.

For an Ubuntu release upgrade, run without a reboot, and use
`jt-ubuntu-upgrade` for the upgrade itself.
