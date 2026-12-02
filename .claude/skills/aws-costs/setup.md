# Access setup

Use this file when `aws sts get-caller-identity --profile personal` fails.
The user owns every console step. Give them the steps, and wait.

## Credentials helper

The `personal` profile in `~/.aws/config` runs
`~/.aws/claude-readonly-credentials.sh` as its `credential_process`. The
helper reads the access key from the user's 1Password `Private` vault, item
`claude-readonly-billing`, and caches it for 12 hours in
`~/.aws/claude-readonly-cache.json`.

Match the error to a fix:

- `authorization timeout` from `op`: the 1Password app waits for the user to
  approve. Ask the user to unlock 1Password, then run the call again.
- `InvalidClientTokenId`: the key was rotated or deleted. Ask the user to
  create a new key (below) and update the 1Password item. Then delete the
  cache file.
- `The config profile (personal) could not be found`, or the helper is
  missing: the machine is new. Ask the user to create both again from the
  description above.

## IAM user

The IAM user `claude-readonly-billing` in the homelab account has these
policies:

- `ViewOnlyAccess` (AWS managed)
- `AWSBillingReadOnlyAccess` (AWS managed)
- An inline policy that allows `cloudwatch:GetMetricData`,
  `cloudwatch:GetMetricStatistics`, `s3:GetLifecycleConfiguration`, and
  `s3:ListBucketMultipartUploads` on `*`

An IAM user reads billing data only after the root user turns on
**IAM user and role access to Billing information** on the Account page.

To create a key, the user opens the IAM user, then
**Security credentials → Create access key → Command Line Interface (CLI)**.
The user must paste the key into 1Password, not into the chat.

When a call fails with `AccessDenied`, tell the user which action is
missing. Ask for that one action, not a wider policy.
