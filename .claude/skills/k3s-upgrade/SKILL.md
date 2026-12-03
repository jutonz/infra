---
name: k3s-upgrade
description: Review every k3s release note between the installed and target version, then upgrade the cluster one node at a time.
disable-model-invocation: true
argument-hint: "[<version>]"
---

# k3s upgrade

Move the cluster one **hop**: from the installed k3s version to one target
version, on every node. You drive every command. The user owns the go, each
fix, and each **unclear** note they accept.

Argument: `<version>` is a k3s tag such as `v1.36.5+k3s1`. Without it, the
script picks the target.

## 1. Target and preflight

```sh
.claude/skills/k3s-upgrade/scripts/release-range.sh [<version>]
```

The script prints the installed version, the target, and the release range.
A hop moves to the newest patch of the current minor, or to the next minor
once the cluster is on the newest patch. It refuses a skipped minor.

Stop on these outputs: `CURRENT` (nothing to do), `MIXED` (a node is
on another version; ask the user), `INVALID`. On `WARNING` (the target is
not yet on the stable channel), ask the user to confirm the target.

Then check one gate: on every node,
`ssh root@<node> cat /etc/rancher/k3s/config.yaml` sets `node-ip` to the
node's `node_ip` in `ansible/k3s-server/hosts.yaml`, and lists both
`jutonz.com` and `192.168.1.21` under `tls-san`. The install in step 5
rewrites the systemd unit without flags, so an option that is missing here
is lost. Without `node-ip`, a restart on the VIP holder can bind flannel to
the VIP, and the node loses its pod network when the VIP moves (Sep 6 and
Dec 3, 2026 incidents). If the gate fails, tell the user to run
`ansible/k3s-server/update.sh`.

Done when you have the target and the range, and the gate passes.

## 2. Branch

```sh
git switch main && git pull && git switch -c jt-k3s-<target>
```

## 3. Impact review

Dispatch a general-purpose subagent. Give it the brief in
[`review.md`](review.md), plus the installed version, the target, the
range, and the review file path `docs/k3s-upgrades/<target>.md`.

When it returns, count the notes in the sources yourself. If your count
differs from its N, send it back with the missing notes.

Done when the review file holds one verdict for each note.

## 4. Gate

Show the user the **affects** and **unclear** rows.

- For each **affects** note that needs a change, propose the fix. Apply it
  after the user approves it, and commit it.
- Investigate each **unclear** note again until it becomes **affects** or
  **no effect**. The user accepts each one that stays **unclear**.

Update the review file as verdicts change, and commit it. Then ask for go.

Done when no **affects** note is left without a fix or an accept, the user
accepted each **unclear** note, and the user said go.

## 5. Upgrade the nodes

On the first node, take a snapshot. k3s appends the node and a timestamp
to the name, so record the full path from the `ls` in the review file:

```sh
ssh root@littlebox k3s etcd-snapshot save --name pre-<target>
ssh root@littlebox ls /var/lib/rancher/k3s/server/db/snapshots/pre-*
```

Upgrade the nodes in this order:

1. littlebox, which is not a VIP host.
2. The VIP host that does not hold the VIP.
3. The VIP host that holds the VIP. Find it with
   `ssh root@<host> ip -4 addr | grep -c 192.168.1.21` on cary and mini.

Do not drain, cordon, or stop keepalived. A k3s restart leaves the
running containers in place. keepalived tracks haproxy, not k3s, and
haproxy spreads API traffic over all three servers, so the VIP stays up.

For each node:

1. Check that every other node is `Ready` and every Longhorn volume is
   healthy. Use the volume health command in
   `.claude/skills/node-maintenance/SKILL.md`. The go from step 4 covers
   this check.
2. Install the target and wait until the node reports it and is `Ready`:

   ```sh
   .claude/skills/k3s-upgrade/scripts/upgrade-node.sh <node> <target>
   ```

   The script ends with `UPGRADED`, or with `TIMEOUT` after 10 minutes.
3. Run `.claude/skills/node-maintenance/scripts/wait-healthy.sh` with
   `run_in_background`, and continue when it reports every volume
   healthy. A replica rebuild can outlast the foreground limit.

A `helm-install-*` job that fails with a 404 for a chart only the
upgraded servers host is expected while versions are mixed. Carry it to
step 6; it is a failure only if it still fails there.

After the first node heals, show the user its state and the step 6
checks, and ask whether to continue.

Done when every node reports the target and every Longhorn volume is
healthy.

## 6. Verify

- Every node in `kubectl get nodes` is `Ready` at the target.
- On every node, flannel uses the node's own address, not `192.168.1.21`.
  `ssh root@<node> 'ip -d link show flannel.1' | grep -o 'local [0-9.]*'`
  prints the node's `node_ip`, and so does the
  `flannel.alpha.coreos.com/public-ip` annotation in `kubectl get node
  <node> -o yaml`.
- `kubectl -n kube-system rollout status` completes for `deploy/traefik`,
  `deploy/coredns`, `deploy/metrics-server`, and
  `deploy/local-path-provisioner`.
- `curl -sS -o /dev/null -w '%{http_code}' https://grafana.home.jutonz.com`
  returns 2xx or 3xx.
- `kubectl get pods -A | grep -E 'CrashLoopBackOff|Error'` finds nothing.

Write the result, the snapshot name, and anything the user accepted into
`Outcome` in the review file. Commit, push, and open the PR.

Done when every check passes and the PR is open.

## When something breaks

A failed install, a node that is not `Ready`, a failed rollout, and a
failed check all stop the run. Do not roll back on your own. Then:

1. Investigate read-only: `kubectl describe`, events, and
   `ssh root@<node> journalctl -u k3s -b`.
2. Search past incidents with `jt-incident`.
3. Give the user the cause and a proposed fix. Also give the rollback:
   the install command with the installed version, and for etcd damage,
   `k3s server --cluster-reset --cluster-reset-restore-path=<snapshot>`
   with the snapshot path from step 5. Change nothing until they approve.
