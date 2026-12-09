#!/bin/bash
# Turn-start check for long-lived waits: lists your running mdwatch waits and node-window watchers, the last job
# events, excluded nodes due for a recheck, and the tail of each watcher log given.
# usage: lrc-watchers [WATCHER_LOG...]
# A wait you expected but that is not listed has died: re-attach it.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
echo "== running watchers"
ps -u "$USER" -o pid=,etime=,args= | grep -E 'mdwatch wait|node[_-]window' | grep -v grep || echo "(none)"
echo "== last job events"
if command -v mdwatch >/dev/null; then mdwatch events 20; else echo "(mdwatch not on PATH)"; fi
if command -v lrc-exclude >/dev/null && due=$(lrc-exclude list -d 2>/dev/null) && (( $(wc -l <<< "$due") > 1 )); then
    echo "== excluded nodes due for a recheck (lrc-exclude, lrc-nodes)"
    echo "$due"
fi
for log in "$@"; do
    echo "== $log"
    tail -n 5 "$log" 2>/dev/null || echo "(missing)"
done
