#!/bin/bash
# Berkelium MCP calls without an MCP client: cluster rules and manifest validation (no auth needed).
# usage: bk-mcp rules                 current admission rules, GPU fleet and storage classes (markdown)
#        bk-mcp validate FILE|-       validate a (multi-document) manifest against the admission rules
#        bk-mcp ping                  check that the MCP endpoint answers
# BK_MCP_URL overrides the endpoint (default https://berkelium.scs.lbl.gov/mcp). Needs curl and jq.
set -euo pipefail
url="${BK_MCP_URL:-https://berkelium.scs.lbl.gov/mcp}"

usage() { sed -n '2,6s/^# \{0,1\}//p' "$0"; exit "${1:-0}"; }

rpc() {
    curl -fsS -m 60 -X POST "$url" -H 'Content-Type: application/json' \
        -H 'Accept: application/json, text/event-stream' ${session:+-H "Mcp-Session-Id: $session"} "$@"
}

start_session() {
    local init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"bk-mcp","version":"1"}}}'
    session="$(rpc -D - -o /dev/null -d "$init" | tr -d '\r' | sed -n 's/^[Mm]cp-[Ss]ession-[Ii]d: //p')"
    [[ -n "$session" ]] || { echo "bk-mcp: no MCP session from $url" >&2; exit 1; }
    rpc -o /dev/null -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
}

call_tool() {
    local body
    body="$(jq -nc --arg name "$1" --argjson args "$2" '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:$name,arguments:$args}}')"
    rpc -d "$body" | awk '{ sub(/^data: /, "") } /^\{/' | jq -r '.result.content[]?.text // .error.message'
}

session=""
case "${1:-}" in
    rules) start_session; call_tool get_cluster_rules_and_specs '{}' ;;
    validate)
        [[ $# -eq 2 ]] || usage 2
        start_session
        call_tool validate_manifest "$(jq -Rsc '{yaml: .}' < "$( [[ "$2" == - ]] && echo /dev/stdin || echo "$2")")" ;;
    ping) start_session; echo "ok $url" ;;
    -h|--help) usage ;;
    *) usage 2 ;;
esac
