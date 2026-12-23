# shellcheck shell=bash
test_inspect_volume_prints_replicas_and_rebuild_errors() {
  fixture volume <<<'state=attached robustness=degraded node=littlebox'
  fixture replicas <<<'NAME          NODE   STATE    FAILED  HEALTHY  DATADIR
pvc-a-r-good  mini   running          2026-12-15T05:48:52Z  pvc-a-1111'
  fixture failed-rebuilds <<<'pvc-a-e-0 2026-12-23T18:20:52Z x1: Failed rebuilding: cannot set rebuilding=false from state error
pvc-b-e-0 2026-12-23T18:20:52Z x1: another volume'
  local output status=0
  output=$(inspect_volume pvc-a) || status=$?
  expect_exit 0 "$status" "$output"
  expect_output "robustness=degraded" "$output"
  expect_output "pvc-a-r-good  mini" "$output"
  expect_output "cannot set rebuilding=false from state error" "$output"
  if grep -qF "another volume" <<<"$output"; then
    echo "  output shows another volume's event" >&2
    return 1
  fi
  [ ! -e "$FAKE_DIR/.ssh-calls" ] || { echo "  ssh ran for a healthy replica" >&2; return 1; }
}

test_inspect_volume_lists_the_data_directory_of_a_never_healthy_replica() {
  fixture volume <<<'state=attached robustness=degraded'
  fixture unhealthy-replicas <<<'pvc-a-r-new cary pvc-a-67b00507'
  fixture pods <<<'instance-manager-cary'
  fixture logs <<<'[pvc-a-r-new] level=error msg="Failed to get size of file volume-snap-3acf.img" error="no such file or directory"
[pvc-a-r-new] level=info msg="Data server connection closed"'
  fixture ssh <<<'-rw-r--r-- 1 root root 158 Dec 18 09:39 volume-snap-3acf.img.meta'
  local output status=0
  output=$(inspect_volume pvc-a) || status=$?
  expect_exit 0 "$status" "$output"
  expect_output "== pvc-a-r-new on cary: instance-manager instance-manager-cary" "$output"
  expect_output 'Failed to get size of file volume-snap-3acf.img' "$output"
  expect_output "volume-snap-3acf.img.meta" "$output"
  expect_output "root@cary" "$(cat "$FAKE_DIR/.ssh-calls")"
  expect_output "/var/lib/longhorn/replicas/pvc-a-67b00507" "$(cat "$FAKE_DIR/.ssh-calls")"
  if grep -qF "Data server connection closed" <<<"$output"; then
    echo "  output shows an info log line" >&2
    return 1
  fi
}

test_inspect_volume_requires_a_volume_name() {
  local output status=0
  output=$(inspect_volume) || status=$?
  [ "$status" != 0 ] || { echo "  want a nonzero exit" >&2; return 1; }
  expect_output "usage: inspect-volume.sh <pvc-name>" "$output"
}
