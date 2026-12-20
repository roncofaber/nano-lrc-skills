#!/bin/bash
# Health of every node of a running job, read on the nodes through a one-task-per-node srun --overlap step (users
# cannot ssh to compute nodes), for a job that runs slower than expected (mdwatch SLOW).
# usage: lrc-job-nodes [-s] JOBID
# One line per node: NODE LOAD1 SWAP_USED_MB SWAP_IN SWAP_OUT CPU_MHZ MEM_AVAIL_MB IB_GBPS IB_ERRORS IB_NEW_ERRORS BASE_MHZ
# [FLAGS], where SWAP_IN and SWAP_OUT are pages per second over five seconds, and the InfiniBand columns give the
# link rate, its error counters since they were last cleared, and the errors added during those five seconds ("-" for
# no InfiniBand port). FLAGS: SWAP (more than 1 GB of swap used, a note: a node with full swap can still run at full
# speed), SWAPPING (more than 100 pages/s moving; a few pages/s is normal), SLOW_CLOCK (CPUs more than 20% below the
# job's median clock), BASE_CLOCK (CPUs at or below LRC_BASE_CLOCK_PCT, default 103, percent of the base clock in
# the CPU model name: turbo off or a power cap, which hits every node of a rack alike and so escapes SLOW_CLOCK), IB_DOWN (port not ACTIVE), IB_RATE (link slower than the job's fastest) and IB_ERRORS (errors
# rising now). Each node flagged other than SWAP gets one lrc-exclude line to add it to your list. -s prints only those suspects, one "NODE FLAG VALUE..." line each (for
# MDWATCH_SLOW_CHECK, so mdwatch names them in its SLOW event).
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
suspects=0
[[ ${1:-} == -s ]] && { suspects=1; shift; }
(( $# == 1 )) && [[ $1 =~ ^[0-9]+$ ]] || { usage >&2; exit 2; }
job=$1
nnodes=$(squeue -h -j "$job" -t R -o %D 2>/dev/null || true)
[[ $nnodes =~ ^[0-9]+$ ]] || { echo "lrc-job-nodes: job $job is not running" >&2; exit 1; }
probe=$(cat <<'SH'
h=$(hostname -s); read -r l _ < /proc/loadavg
s=$(awk '/^SwapTotal/{t=$2} /^SwapFree/{f=$2} /^MemAvailable/{a=$2} END{printf "%d %d", (t-f)/1024, a/1024}' /proc/meminfo)
port=$(ls -d /sys/class/infiniband/*/ports/* 2>/dev/null | head -n 1)
ibe() { [[ -n $port ]] && cat "$port"/counters/{symbol_error,link_downed,port_rcv_errors,port_rcv_remote_physical_errors,local_link_integrity_errors,excessive_buffer_overrun_errors,link_error_recovery} 2>/dev/null | awk '{s+=$1} END{print s+0}'; }
e0=$(ibe)
v=$(vmstat 5 2 | tail -n 1 | awk '{print $7, $8}')
e1=$(ibe)
m=$(awk -F: '/^cpu MHz/{s+=$2; n++} END{printf "%d", n ? s/n : 0}' /proc/cpuinfo)
b=$(grep -m 1 -o '@ *[0-9.]*GHz' /proc/cpuinfo | awk '{gsub(/[@ GHz]/, ""); printf "%d", $0 * 1000}')
ib="- - -"
if [[ -n $port ]]; then
    r=$(awk '{print $1}' "$port/rate" 2>/dev/null); grep -q ACTIVE "$port/state" 2>/dev/null || r=0
    ib="${r:-0} $e1 $(( e1 - e0 ))"
fi
set -- $s; echo "$h $l $1 $v $m $2 $ib ${b:-0}"
SH
)
timeout 120 srun --jobid="$job" --overlap -N "$nnodes" --ntasks-per-node=1 bash -c "$probe" 2>/dev/null | sort | awk -v only="$suspects" -v bpct="${LRC_BASE_CLOCK_PCT:-103}" '
    { line[NR] = $0; mhz[NR] = $6; n = NR; if ($8 != "-" && $8 > maxr) maxr = $8 }
    END {
        for (i = 1; i <= n; i++) s[i] = mhz[i]
        for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (s[j] < s[i]) { t = s[i]; s[i] = s[j]; s[j] = t }
        med = n ? s[int((n + 1) / 2)] : 0
        for (i = 1; i <= n; i++) {
            split(line[i], f, " "); fl = ""; ev = ""
            if (f[3] > 1024) fl = fl " SWAP"
            if (f[4] + f[5] > 100) { fl = fl " SWAPPING"; ev = ev " SWAPPING si=" f[4] " so=" f[5] }
            if (med > 0 && f[6] < 0.8 * med) { fl = fl " SLOW_CLOCK"; ev = ev " SLOW_CLOCK " f[6] "MHz (median " med ")" }
            if (f[11] > 0 && f[6] <= f[11] * bpct / 100) { fl = fl " BASE_CLOCK"; ev = ev " BASE_CLOCK " f[6] "MHz (base " f[11] ")" }
            if (f[8] != "-" && f[8] == 0) { fl = fl " IB_DOWN"; ev = ev " IB_DOWN" }
            else if (f[8] != "-" && f[8] < maxr) { fl = fl " IB_RATE"; ev = ev " IB_RATE " f[8] "Gb/s (best " maxr ")" }
            if (f[10] != "-" && f[10] > 0) { fl = fl " IB_ERRORS"; ev = ev " IB_ERRORS +" f[10] " in 5 s" }
            if (!only) print line[i] fl
            if (ev != "") { bad[++nb] = f[1]; why[nb] = substr(ev, 2) }
        }
        for (i = 1; i <= nb; i++)
            if (only) print bad[i], why[i]
            else printf "suggest: lrc-exclude add -m \"slow job '"$job"'\" -e \"%s\" %s\n", why[i], bad[i]
    }'
rc=${PIPESTATUS[0]}
(( rc == 0 )) || { echo "lrc-job-nodes: srun step failed (exit $rc)" >&2; exit 1; }
