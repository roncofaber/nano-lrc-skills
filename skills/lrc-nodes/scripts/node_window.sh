#!/bin/bash
# shellcheck disable=SC1090,SC2154  # registry entries are sourced and assign host, pid, started, timeout, cwd, script, args
# Wait until N usable idle nodes are free in one partition, then print the partition and node list.
# usage: lrc-node-window -n N -p PART[,PART...] [-x EXCLUDE_FILE] [-q QUEUE_FILE] [-i SECONDS] [-t SECONDS] [-l LOGFILE]
# Defaults: -i 300 -t 172800, readings to stderr (or -l LOGFILE); -x replaces the excluded-nodes list. Counts only nodes in the exact "idle"
# state ("idle*", "idle~" and the like are not usable), expands node lists before removing excluded nodes, and
# writes one timestamped line per reading so a stopped watcher is visible in its log. When a window opens it prints
# only "WINDOW PART n1,n2,..." on stdout (and logs it) and exits 0; it exits 124 on timeout.
# With -q, each window instead runs the first line of QUEUE_FILE with bash (WINDOW_PARTITION and WINDOW_NODES set),
# removes it, logs "RUN cmd", its output and "EXIT rc cmd", and keeps watching until the queue is empty (exit 0).
# With -l, the watcher's PID is in LOGFILE.pid while it runs: stop it with kill "$(cat LOGFILE.pid)". A second watcher
# on the same log is refused (exit 2) while the first is alive, on any login node. With -l the watcher is also
# registered on NFS, so one lost with its login node (reboot) can be restarted elsewhere with lrc-watchers --restore;
# a watcher stopped with kill is not restored.
set -euo pipefail
argv=("$@")
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
need="" parts="" exclude_file="" queue="" interval=300 timeout=172800 log=/dev/stderr
while getopts "n:p:x:q:i:t:l:" opt; do
    case $opt in
        n) need=$OPTARG ;; p) parts=$OPTARG ;; x) exclude_file=$OPTARG ;; q) queue=$OPTARG ;;
        i) interval=$OPTARG ;; t) timeout=$OPTARG ;; l) log=$OPTARG ;;
        *) sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
    esac
done
[[ $need =~ ^[1-9][0-9]*$ && -n $parts ]] || { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2; }

source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
[[ -n $exclude_file ]] && export EXCLUDE_NODES_FILE=$exclude_file
declare -A excluded=()
nodes=$(lrc_excluded_nodes) || exit 2
for node in ${nodes//,/ }; do excluded[$node]=1; done

log_line() { echo "$(date +%FT%T) $1" >> "$log"; }

signalled=""
if [[ $log != /dev/stderr ]]; then
    log=$(readlink -f "$log")
    pidfile=$log.pid entry=$(lrc_registry_entry "$log")
    if [[ -s $entry ]]; then
        other=$(set +u; source "$entry"; [[ $pid != "$$" ]] && echo "$host $pid ${pid_start:-}")
        # shellcheck disable=SC2086
        if [[ -n $other ]] && [[ $(lrc_watcher_state $other) == alive ]]; then
            read -r ohost opid _ <<< "$other"
            echo "lrc-node-window: watcher $opid on $ohost already uses $log" >&2
            exit 2
        fi
    fi
    if [[ -s $pidfile ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null && grep -qaE 'node[_-]window' "/proc/$(cat "$pidfile")/cmdline" 2>/dev/null; then
        echo "lrc-node-window: watcher $(cat "$pidfile") already uses $log" >&2
        exit 2
    fi
    echo $$ > "$pidfile"
    mkdir -p "$(lrc_registry_dir)"
    {
        printf 'host=%q\nboot_id=%q\npid=%q\npid_start=%q\nstarted=%q\ntimeout=%q\ncwd=%q\nlog=%q\nscript=%q\n' \
            "$(hostname -s)" "$(lrc_boot_id)" "$$" "$(lrc_pid_start $$)" "$(date +%s)" "$timeout" "$PWD" "$log" "$(readlink -f "$0")"
        printf 'args=('; printf '%q ' "${argv[@]}"; printf ')\n'
    } > "$entry.tmp" && mv "$entry.tmp" "$entry"
    # a normal end removes the entry; a signal (kill, or a reboot) leaves it marked for lrc-watchers --restore
    trap 'rm -f "$pidfile"; if [[ -n $signalled ]]; then echo "signalled=$(date +%s)" >> "$entry"; else rm -f "$entry"; fi' EXIT
fi
trap 'signalled=1; log_line "stopped by signal"; exit 143' TERM INT HUP

start=$SECONDS
while :; do
    if [[ -n $queue && ! -s $queue ]]; then
        log_line "queue empty"
        exit 0
    fi
    readings=() opened=""
    for part in ${parts//,/ }; do
        usable=()
        while read -r node; do
            [[ -z ${excluded[$node]:-} ]] && usable+=("$node")
        done < <(sinfo -h -N -p "$part" -o '%N %t' | awk '$2 == "idle" {print $1}' | sort -u)
        readings+=("$part=${#usable[@]}")
        if (( ${#usable[@]} >= need )); then
            nodes=$(IFS=,; echo "${usable[*]:0:$need}")
            [[ $log == /dev/stderr ]] || log_line "WINDOW $part $nodes"
            echo "WINDOW $part $nodes"
            [[ -n $queue ]] || exit 0
            command=$(head -n 1 "$queue")
            sed -i '1d' "$queue"
            log_line "RUN $command"
            rc=0
            if [[ $log == /dev/stderr ]]; then
                WINDOW_PARTITION=$part WINDOW_NODES=$nodes bash -c "$command" >&2 || rc=$?
            else
                WINDOW_PARTITION=$part WINDOW_NODES=$nodes bash -c "$command" >> "$log" 2>&1 || rc=$?
            fi
            log_line "EXIT $rc $command"
            opened=1
            break
        fi
    done
    [[ -n $opened ]] || log_line "need $need idle: ${readings[*]}"
    if (( SECONDS - start >= timeout )); then
        log_line "timeout after ${timeout}s"
        exit 124
    fi
    sleep "$interval" & wait $!
done
