---
name: snapcast-upgrade
description: Upgrade snapserver and every snapclient to one Snapcast release, so all of them run the same version.
disable-model-invocation: true
argument-hint: "[<version>]"
---

# Snapcast upgrade

Move snapserver and every snapclient to one **target** release. The server
and the clients must end on the same version. You drive every command. The
user owns the go and each fix.

Argument: `<version>` is a release such as `0.36.0`. Without it, the target
is the latest release.

## 1. Target

```sh
.claude/skills/snapcast-upgrade/scripts/versions.sh
```

The script prints the latest release, the version that each playbook pins,
and the live version of snapserver and of each connected client. The
**range** is every release after the pinned version, up to the target.

Stop and tell the user when the pins and every live version already equal
the target. When a live version differs from its pin, tell the user: a host
missed a playbook run, and the upgrade fixes it.

Done when you have the target and the range.

## 2. Release review

Read the notes of each release in the range:

```sh
gh release view v<version> -R snapcast/snapcast
```

Give each release one verdict: **affects** or **no effect**. A note
affects us when it changes something that this repo sets:

- a key in `ansible/snapserver/files/snapserver.conf`, or an option in
  `ansible/snapserver/files/snapserver`;
- a snapclient option in the `clientOpts` of `ansible/snapclient/hosts.yaml`;
- a build dependency or a CMake option that the snapclient Docker build
  uses;
- the Server.GetStatus JSON that `ansible/snapserver/files/metrics.rb` and
  `scripts/versions.sh` read;
- the server–client protocol.

Then check that the release has the asset that the snapserver playbook
downloads. The server host `mini` runs Ubuntu, but it installs the Debian
bookworm build:

```sh
gh release view v<target> -R snapcast/snapcast --json assets --jq '.assets[].name' | grep amd64_bookworm
```

Without `snapserver_<target>-1_amd64_bookworm.deb`, stop and ask the user
which asset to use.

Show the user each **affects** note and a proposed fix, then ask for go.

Done when each release in the range has a verdict, each **affects** note
has a fix or an accept from the user, and the user said go.

## 3. Branch

```sh
git switch main && git pull && git switch -c jt-snapcast-<target>
```

Set `version` to the target in `ansible/snapserver/playbook.yaml` and in
`ansible/snapclient/playbook.yaml`. Apply each fix from step 2, and commit
as `Upgrade snapcast to <target>`.

## 4. Deploy

Upgrade the server first, then the clients. Run each script from its own
directory, because it reads `./hosts.yaml`:

```sh
cd ansible/snapserver && ./update.sh
cd ansible/snapclient && ./update.sh
```

The snapclient playbook compiles snapclient in Docker on this machine, so
Docker must be running. The `speaker` build runs under armv6 emulation and
takes a long time: start it with `run_in_background`.

Done when both playbooks end with `failed=0` for every host.

## 5. Verify

Run `scripts/versions.sh` again. Every pin and every live version must
equal the target, and each host in `ansible/snapclient/hosts.yaml` must
show as a live client. Then ask the user to play audio and confirm that
each speaker plays it.

Push and open the PR. Done when the versions match, the user heard every
speaker, and the PR is open.

## When something breaks

A failed playbook, a missing client, or a silent speaker stops the run.
Investigate read-only: `journalctl -u snapserver -b` or
`journalctl -u snapclient -b` over ssh as the host's `ansible_user` in
`hosts.yaml`, and search past incidents with
`jt-incident`. Give the user the cause and a fix. The rollback is the old
`version` in both playbooks and one more deploy. Change nothing until the
user approves.
