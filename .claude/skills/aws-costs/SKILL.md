---
name: aws-costs
description: Attribute the homelab AWS bill to S3 operations and Longhorn volumes through Cost Explorer. Use when the AWS bill grows or looks wrong, or to check whether a cost change worked.
---

# AWS costs

**Attribute** every cost line to an S3 operation, a bucket prefix, and the
cluster object that causes it. A bill line counts as attributed only when you
can name all three, or name the line as outside the cluster.

Run every command with `--profile personal`. The other profiles in
`~/.aws/config` belong to employers and clients.

## 1. Access

```sh
aws sts get-caller-identity --profile personal
```

Done when the ARN ends in `user/claude-readonly-billing`. If the call fails,
follow [`setup.md`](setup.md).

## 2. Trend

```sh
.claude/skills/aws-costs/costs.sh services
```

Done when you know the total for each month and the services that cost over
$1 a month. Name the month where the growth starts.

## 3. Attribute

For each service over $1 a month, run `costs.sh usage <service>`, then
`costs.sh operations <service>`. For the largest operation, run
`costs.sh daily <service> <operation>`. The daily shape tells you the cause:
a flat rate points to a scheduled job, and a weekly spike points to a weekly
job.

Then find the cause in the bucket and the cluster. For S3, compare the
operation with the Longhorn facts below, list the bucket prefixes, and match
each prefix to a Longhorn volume and its PVC through
`.status.kubernetesStatus` on `volumes.longhorn.io`.

Done when every cost line over $1 in the newest complete month is
attributed.

## 4. Report

Give the user a table of the newest complete month by operation, the
attribution of each line, and the change against the baseline below. Then
give the options with an estimate of the monthly savings for each.

## Reference

### Cost of the investigation

- Each Cost Explorer request costs $0.01. Each `costs.sh` call is one request.
- S3 LIST requests cost $0.005 per 1,000. A walk of the bucket by prefix
  costs fractions of a cent.
- Cost Explorer data lags about a day, and the newest month is partial.

### Longhorn backups in `jt-longhorn-backup`

- A volume lives at `backupstore/volumes/<xx>/<yy>/<pvc-name>/`. Its blocks
  live under `blocks/<xx>/<yy>/<hash>.blk`, so a large volume has up to
  65,536 block directories.
- Each delete of a backup makes Longhorn list every block directory of the
  volume: one LIST request for each directory. Retention on a recurring job
  deletes one backup per run, so the LIST count follows the job schedule and
  the volume size.
- Retention deletes only the backups that carry the job's `RecurringJob`
  label. A backup from a job the volume left, or a manual backup, stays until
  someone deletes it.
- The five `seaweedfs/data-volume-large-*` volumes are in the
  `s3-backup-weekly` group. The label is on the Longhorn Volume objects, not
  in the repo, because a StatefulSet claim template cannot change.
- Those five volumes keep 7 `s3-backup-daily` backups from before
  2026-12-02 on purpose. Each delete would cost about $1 in LIST requests,
  more than the storage that the backups hold.

### Baseline

- November 2026: $36.49 in total. `ListBucket` cost $25.28 (5.06M requests,
  160k–195k a day), storage cost $10.58 (460 GB), and other requests cost
  $0.63.
- On 2026-12-02 the SeaweedFS data volumes moved from daily to weekly backups
  (PR #208). The expected result is about $14–15 a month, with a `ListBucket`
  spike on Sundays and a low rate on the other days.
- A move of those volumes to a 16 MiB `backupBlockSize` was deferred. The
  field cannot change on an existing volume, and it saves about $3 a month
  after the weekly change.
