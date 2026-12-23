# shellcheck shell=bash
test_wait_healthy_exits_0_when_every_volume_is_healthy() {
  fixture volumes <<<'pvc-a attached healthy
pvc-b detached unknown'
  local output status=0
  output=$(wait_healthy) || status=$?
  expect_exit 0 "$status" "$output"
  expect_output "every volume is healthy" "$output"
}

test_wait_healthy_exits_2_when_a_rebuild_failed_and_none_runs() {
  fixture volumes <<<'pvc-a attached degraded'
  fixture engines <<<'pvc-a'
  fixture failed-rebuilds <<<'2099-01-01T00:00:00Z pvc-a-e-0 Failed rebuilding replica: replica is purging snapshots'
  local output status=0
  output=$(wait_healthy) || status=$?
  expect_exit 2 "$status" "$output"
  expect_output "pvc-a: Failed rebuilding replica: replica is purging snapshots" "$output"
}

test_wait_healthy_ignores_old_failures_and_running_rebuilds() {
  local degraded='pvc-old attached degraded
pvc-busy attached degraded'
  fixture volumes/1 <<<"$degraded"
  fixture volumes/2 <<<"$degraded"
  fixture volumes/3 <<<"$degraded"
  fixture volumes/4 <<<'pvc-old attached healthy
pvc-busy attached healthy'
  fixture engines <<<'pvc-busy 10%'
  fixture failed-rebuilds <<<'2000-01-01T00:00:00Z pvc-old-e-0 old failure
2099-01-01T00:00:00Z pvc-busy-e-0 failed once, retry running'
  local output status=0
  output=$(wait_healthy) || status=$?
  expect_exit 0 "$status" "$output"
}
