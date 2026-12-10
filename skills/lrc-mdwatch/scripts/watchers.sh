#!/bin/bash
# Turn-start check for long-lived waits: lists your running mdwatch waits and node-window watchers, the last job
# events, excluded nodes due for a recheck, and the tail of each watcher log given.
# usage: lrc-watchers [WATCHER_LOG...]
#        lrc-watchers --session   short summary for an agent's session start (a SessionStart hook); prints nothing
#                                 when you have no jobs, watchers or recent job problems
# A wait you expected but that is not listed has died: re-attach it.
set -euo pipefail
# match the command, not the whole argument list: an agent whose prompt mentions "node-window" is not a watcher
procs() {
    ps -u "$USER" -o pid=,etime=,args= | awk -v want="$1" '{
        cmd = $3; if (cmd ~ /(^|\/)(bash|sh)$/) cmd = $4
        if ((want ~ /wait/ && cmd ~ /(^|\/)mdwatch$/ && ($4 == "wait" || $5 == "wait")) || cmd ~ /(^|\/)lrc-node-window$|node_window\.sh$/) print }'
}
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }

if [[ ${1:-} == --session ]]; then
    watchers=$(procs window | awk '{
        out = "PID " $1 ", up " $2 ":"
        for (i = 3; i < NF; i++) if ($i ~ /^-[nqlt]$/) out = out " " $i " " $(i + 1)
        print out }' || true)
    jobs=$(timeout 20 squeue -u "$USER" -h -o '%T' 2>/dev/null | sort | uniq -c | awk '{printf "%s%s %s", sep, $1, $2; sep=", "}' || true)
    since=$(date -u -d '-24 hours' +%FT%TZ)
    problems=""
    if command -v mdwatch >/dev/null; then
        problems=$(timeout 20 mdwatch events 500 2>/dev/null | awk -v s="$since" '$1 >= s && $2 ~ /^(FAILED|TIMEOUT|OUT_OF_MEMORY|NODE_FAIL|BOOT_FAIL|PREEMPTED|DEADLINE|STALLED|SLOW|SHORT_OF_TARGET|PENDING_TOO_LONG|DEPENDENCY_NEVER_SATISFIED)$/' | tail -n 15 || true)
        warn=$(timeout 20 mdwatch status 2>/dev/null | sed -n '/warnings (last/,$p' || true)
    fi
    [[ -z "$watchers$jobs$problems${warn:-}" ]] && exit 0
    echo "Lawrencium state at session start (lrc-watchers --session; details: lrc-watchers, mdwatch events, mdwatch show JOBID):"
    echo "- SLURM jobs: ${jobs:-none}"
    if [[ -n "$watchers" ]]; then echo "- node-window watchers (detached, still running):"; sed 's/^/    /' <<< "$watchers"; fi
    if [[ -n "$problems" ]]; then echo "- job problems in the last 24 h:"; sed 's/^/    /' <<< "$problems"; fi
    [[ -n "${warn:-}" ]] && sed 's/^ */- /;2,$s/^- /    /' <<< "$warn"
    echo "- background mdwatch waits from an earlier agent session are gone: re-attach any you still need."
    exit 0
fi
echo "== running watchers"
out=$(procs wait); echo "${out:-(none)}"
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
