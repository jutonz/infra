#!/bin/bash
# Each Cost Explorer request costs $0.01 (https://aws.amazon.com/aws-cost-management/pricing/).
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: costs.sh services [months]                  cost by service, monthly (default 12)
       costs.sh usage <service> [months]           cost and quantity by usage type (default 3)
       costs.sh operations <service> [months]      cost and quantity by API operation (default 2)
       costs.sh daily <service> <operation> [days] daily quantity of one operation (default 30)

<service> is the Cost Explorer name, such as "Amazon Simple Storage Service".
Rows under $0.01 are left out. The newest month or day is partial.
EOF
  exit 2
}

months_ago() { date -v1d -v-"$1"m +%Y-%m-%d; }
days_ago() { date -v-"$1"d +%Y-%m-%d; }
service_filter() { jq -cn --arg s "$1" '{Dimensions: {Key: "SERVICE", Values: [$s]}}'; }

ce() {
  aws ce get-cost-and-usage --profile personal --output json "$@"
}

monthly_groups() {
  jq -r '.ResultsByTime[] | .TimePeriod.Start[0:7] as $m | .Groups[]
    | select((.Metrics.UnblendedCost.Amount | tonumber) >= 0.01)
    | [$m, .Keys[0],
       (.Metrics.UnblendedCost.Amount | tonumber * 100 | round / 100),
       (.Metrics.UsageQuantity.Amount // "0" | tonumber | round),
       (.Metrics.UsageQuantity.Unit // "")]
    | @tsv'
}

today=$(date +%Y-%m-%d)

case "${1:-}" in
  services)
    ce --time-period Start="$(months_ago $((${2:-12} - 1)))",End="$today" \
      --granularity MONTHLY --metrics UnblendedCost \
      --group-by Type=DIMENSION,Key=SERVICE | monthly_groups | cut -f1-3
    ;;
  usage | operations)
    [[ $# -ge 2 ]] || usage
    key=USAGE_TYPE
    default_months=3
    if [[ $1 == operations ]]; then
      key=OPERATION
      default_months=2
    fi
    ce --time-period Start="$(months_ago $((${3:-$default_months} - 1)))",End="$today" \
      --granularity MONTHLY --metrics UnblendedCost UsageQuantity \
      --filter "$(service_filter "$2")" \
      --group-by Type=DIMENSION,Key="$key" | monthly_groups
    ;;
  daily)
    [[ $# -ge 3 ]] || usage
    filter=$(jq -cn --arg s "$2" --arg o "$3" \
      '{And: [{Dimensions: {Key: "SERVICE", Values: [$s]}}, {Dimensions: {Key: "OPERATION", Values: [$o]}}]}')
    ce --time-period Start="$(days_ago "${4:-30}")",End="$today" \
      --granularity DAILY --metrics UsageQuantity --filter "$filter" |
      jq -r '.ResultsByTime[] | [.TimePeriod.Start, (.Total.UsageQuantity.Amount | tonumber | round)] | @tsv'
    ;;
  *)
    usage
    ;;
esac
