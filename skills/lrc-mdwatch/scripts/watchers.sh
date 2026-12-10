#!/bin/bash
# shellcheck disable=SC1090,SC2154  # registry entries are sourced and assign host, pid, started, timeout, cwd, script, args
# Turn-start check for long-lived waits: lists your running mdwatch waits and node-window watchers, the last job
# events, excluded nodes due for a recheck, and the tail of each watcher log given.
# usage: lrc-watchers [WATCHER_LOG...]
#        lrc-watchers --session   short summary for an agent's session start (a SessionStart hook); prints nothing
#                                 when you have no jobs, watchers, recent job problems or login-node problems
#        lrc-watchers --restore [--dry-run]   restart registered lrc-node-window watchers that a reboot or crash
#                                 killed, on this login node, with their remaining timeout and queue; watchers still
#                                 alive on any login node are left alone, and ones stopped with kill are forgotten
# A wait you expected but that is not listed has died: re-attach it.
set -euo pipefail
# match the command, not the whole argument list: an agent whose prompt mentions "node-window" is not a watcher
procs() {
    ps -u "$USER" -o pid=,etime=,args= | awk -v want="$1" '{
        cmd = $3; if (cmd ~ /(^|\/)(bash|sh)$/) cmd = $4
        if ((want ~ /wait/ && cmd ~ /(^|\/)mdwatch$/ && ($4 == "wait" || $5 == "wait")) || cmd ~ /(^|\/)lrc-node-window$|node_window\.sh$/) print }'
}
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"

# one line per registry entry: "STATE ENTRY" with STATE alive, dead-rebooted, dead-crashed, unreachable or stopped
registry_states() {
    local e st host boot_id pid pid_start signalled
    for e in "$(lrc_registry_dir)"/*.watcher; do
        [[ -e $e ]] || continue
        IFS='|' read -r host boot_id pid pid_start signalled < <(set +u; source "$e"; echo "$host|$boot_id|$pid|${pid_start:-}|${signalled:-}")
        st=$(lrc_watcher_state "$host" "$pid" "$pid_start")
        case $st in
            alive) echo "alive $e" ;;
            unreachable) echo "unreachable $e" ;;
            *) if [[ ${st#dead } != "$boot_id" ]]; then echo "dead-rebooted $e"
               elif [[ -n $signalled ]]; then echo "stopped $e"
               else echo "dead-crashed $e"; fi ;;
        esac
    done
}

restore() {
    local dry=$1 dir st e now remaining log args q i newpid n=0
    dir=$(lrc_registry_dir); [[ -d $dir ]] || { echo "no registered watchers"; return 0; }
    exec 8> "$dir/.lock"
    flock -w 120 8 || { echo "lrc-watchers: another restore holds $dir/.lock" >&2; return 1; }
    now=$(date +%s)
    while read -r st e; do
        n=$((n + 1))
        # shellcheck disable=SC1090
        ( set +u; source "$e"
          case $st in
              alive) echo "alive: $log on $host (PID $pid)"; exit 0 ;;
              stopped) echo "forgotten: $log (stopped with kill on $host)"; [[ $dry ]] || rm -f "$e"; exit 0 ;;
              unreachable) echo "skipped: $log (cannot reach $host to check PID $pid; restore there, or stop it first)"; exit 0 ;;
          esac
          remaining=$(( started + timeout - now ))
          q=""; for (( i = 0; i < ${#args[@]}; i++ )); do [[ ${args[i]} == -q ]] && q=${args[i+1]}; done
          [[ -n $q && $q != /* ]] && q="$cwd/$q"
          if (( remaining <= 0 )); then echo "expired: $log (timeout passed)"; [[ $dry ]] || rm -f "$e"; exit 0; fi
          if [[ -n $q && ! -s $q ]]; then echo "forgotten: $log (queue $q is empty)"; [[ $dry ]] || rm -f "$e"; exit 0; fi
          why=${st#dead-}
          if [[ $dry ]]; then echo "would restore: $log (was on $host, $why, ${remaining}s left)"; exit 0; fi
          new=(); t_set=""
          for (( i = 0; i < ${#args[@]}; i++ )); do
              if [[ ${args[i]} == -t ]]; then new+=(-t "$remaining"); i=$((i + 1)); t_set=1; else new+=("${args[i]}"); fi
          done
          [[ $t_set ]] || new+=(-t "$remaining")
          cd "$cwd" || { echo "cannot restore $log: $cwd is gone"; exit 0; }
          setsid nohup "$script" "${new[@]}" > /dev/null 2>&1 < /dev/null 8>&- &
          newpid=$!
          # hold the lock until the new watcher has registered, so a restore on another node sees it alive
          for (( i = 0; i < 60; i++ )); do
              [[ $(set +u; source "$e" 2>/dev/null; echo "$pid") == "$newpid" ]] && break
              kill -0 "$newpid" 2>/dev/null || break
              sleep 0.5
          done
          if kill -0 "$newpid" 2>/dev/null; then
              echo "restored: $log on $(hostname -s) (PID $newpid; was on $host, $why; ${remaining}s left)"
          else
              echo "failed to restore $log: see its log"
          fi )
    done < <(registry_states)
    (( n )) || echo "no registered watchers"
}

case ${1:-} in
    --restore) restore "$([[ ${2:-} == --dry-run ]] && echo 1)"; exit $? ;;
esac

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
    health=""
    if command -v loginctl >/dev/null && [[ $(loginctl show-user "$USER" -p Linger --value 2>/dev/null) == no ]]; then
        health+="    linger is off on $(hostname -s): your timers stop at logout and every reboot; run lrc-resume"$'\n'
    fi
    for t in "${XDG_CONFIG_HOME:-$HOME/.config}"/systemd/user/timers.target.wants/*.timer; do
        [[ -e $t ]] || continue
        systemctl --user is-active --quiet "${t##*/}" 2>/dev/null || health+="    ${t##*/} is enabled but not running on $(hostname -s): run lrc-resume"$'\n'
    done
    dead=$(registry_states | grep -c '^dead' || true)
    (( dead )) && health+="    $dead registered node-window watcher(s) died with a reboot or crash: run lrc-watchers --restore"$'\n'
    [[ -z "$watchers$jobs$problems${warn:-}$health" ]] && exit 0
    echo "Lawrencium state at session start (lrc-watchers --session; details: lrc-watchers, mdwatch events, mdwatch show JOBID):"
    echo "- SLURM jobs: ${jobs:-none}"
    if [[ -n "$watchers" ]]; then echo "- node-window watchers (detached, still running):"; sed 's/^/    /' <<< "$watchers"; fi
    if [[ -n "$problems" ]]; then echo "- job problems in the last 24 h:"; sed 's/^/    /' <<< "$problems"; fi
    [[ -n "$health" ]] && printf -- '- login node problems:\n%s' "$health"
    [[ -n "${warn:-}" ]] && sed 's/^ */- /;2,$s/^- /    /' <<< "$warn"
    echo "- background mdwatch waits from an earlier agent session are gone: re-attach any you still need."
    exit 0
fi
echo "== running watchers"
out=$(procs wait); echo "${out:-(none)}"
if [[ -n $(ls "$(lrc_registry_dir)"/*.watcher 2>/dev/null) ]]; then
    echo "== registered node-window watchers (lrc-watchers --restore restarts dead ones)"
    while read -r st e; do
        ( set +u; source "$e"; echo "$st  $host  PID $pid  $log" )
    done < <(registry_states)
fi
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
