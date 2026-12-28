#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)

pinned() {
  sed -nE 's/^ *version: "([^"]+)"/\1/p' "$repo_root/ansible/$1/playbook.yaml"
}

echo "latest    $(gh release view -R snapcast/snapcast --json tagName --jq .tagName)"
echo "pinned    snapserver $(pinned snapserver)  snapclient $(pinned snapclient)"

curl -sS -m 5 http://192.168.1.94:1780/jsonrpc \
  -d '{"id":0,"jsonrpc":"2.0","method":"Server.GetStatus"}' |
  jq -r '
    "live      snapserver \(.result.server.server.snapserver.version)",
    (.result.server.groups[].clients[]
      | select(.connected and .host.name != "Snapweb client")
      | "live      \(.host.name) \(.snapclient.version)")'
