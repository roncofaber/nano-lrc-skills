#!/bin/bash
# Health of every node of a running job, read on the nodes through a one-task-per-node srun --overlap step (users
# cannot ssh to compute nodes), for a job that runs slower than expected (mdwatch SLOW).
# usage: lrc-job-nodes JOBID
# One line per node: NODE LOAD1 SWAP_USED_MB SWAP_IN SWAP_OUT CPU_MHZ MEM_AVAIL_MB [FLAGS], where SWAP_IN and
# SWAP_OUT are pages per second over five seconds. FLAGS: SWAP (more than 1 GB of swap used, a note: a node with
# full swap can still run at full speed), SWAPPING (pages moving now) and SLOW_CLOCK (CPUs more than 20% below the
# job's median clock). Each SWAPPING or SLOW_CLOCK node gets one lrc-exclude line to add it to your list.
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
(( $# == 1 )) && [[ $1 =~ ^[0-9]+$ ]] || { usage >&2; exit 2; }
job=$1
nnodes=$(squeue -h -j "$job" -t R -o %D 2>/dev/null || true)
[[ $nnodes =~ ^[0-9]+$ ]] || { echo "lrc-job-nodes: job $job is not running" >&2; exit 1; }
probe=$(cat <<'SH'
h=$(hostname -s); read -r l _ < /proc/loadavg
s=$(awk '/^SwapTotal/{t=$2} /^SwapFree/{f=$2} /^MemAvailable/{a=$2} END{printf "%d %d", (t-f)/1024, a/1024}' /proc/meminfo)
v=$(vmstat 5 2 | tail -n 1 | awk '{print $7, $8}')
m=$(awk -F: '/^cpu MHz/{s+=$2; n++} END{printf "%d", n ? s/n : 0}' /proc/cpuinfo)
set -- $s; echo "$h $l $1 $v $m $2"
SH
)
timeout 120 srun --jobid="$job" --overlap -N "$nnodes" --ntasks-per-node=1 bash -c "$probe" 2>/dev/null | sort | awk '
    { line[NR] = $0; mhz[NR] = $6; n = NR }
    END {
        for (i = 1; i <= n; i++) s[i] = mhz[i]
        for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (s[j] < s[i]) { t = s[i]; s[i] = s[j]; s[j] = t }
        med = n ? s[int((n + 1) / 2)] : 0
        for (i = 1; i <= n; i++) {
            split(line[i], f, " "); fl = ""
            if (f[3] > 1024) fl = fl " SWAP"
            if (f[4] + f[5] > 0) fl = fl " SWAPPING"
            if (med > 0 && f[6] < 0.8 * med) fl = fl " SLOW_CLOCK"
            print line[i] fl
            if (fl ~ /SWAPPING|SLOW_CLOCK/) bad[++nb] = f[1] ":" fl
        }
        for (i = 1; i <= nb; i++) {
            split(bad[i], b, ":")
            printf "suggest: lrc-exclude add -m \"slow job '"$job"'\" -e \"%s on %s\" %s\n", substr(b[2], 2), b[1], b[1]
        }
    }'
rc=${PIPESTATUS[0]}
(( rc == 0 )) || { echo "lrc-job-nodes: srun step failed (exit $rc)" >&2; exit 1; }
