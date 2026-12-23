#!/usr/bin/env bash
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
scripts=$(dirname "$here")
export PATH="$here/bin:$PATH"
export WAIT_HEALTHY_POLL=0

failures=0

run_test() {
  local name=$1
  export FAKE_DIR
  FAKE_DIR=$(mktemp -d)
  if "$name" && [ ! -e "$FAKE_DIR/.failed" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    failures=$((failures + 1))
  fi
  rm -rf "$FAKE_DIR"
}

fixture() {
  mkdir -p "$(dirname "$FAKE_DIR/$1")"
  cat >"$FAKE_DIR/$1"
}

expect_exit() {
  local want=$1 got=$2 output=$3
  if [ "$got" != "$want" ]; then
    echo "  want exit $want, got $got. Output:" >&2
    sed 's/^/    /' <<<"$output" >&2
    touch "$FAKE_DIR/.failed"
    return 1
  fi
}

expect_output() {
  local pattern=$1 output=$2
  if ! grep -qF -- "$pattern" <<<"$output"; then
    echo "  output lacks: $pattern. Output:" >&2
    sed 's/^/    /' <<<"$output" >&2
    touch "$FAKE_DIR/.failed"
    return 1
  fi
}

wait_healthy() {
  timeout 10 "$scripts/wait-healthy.sh" 2>&1
}

inspect_volume() {
  timeout 10 "$scripts/inspect-volume.sh" "$@" 2>&1
}

for file in "$here"/test-*.sh; do
  # shellcheck source=/dev/null
  source "$file"
done

for name in $(declare -F | awk '$3 ~ /^test_/ { print $3 }'); do
  run_test "$name"
done

((failures == 0))
