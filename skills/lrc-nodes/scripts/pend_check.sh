#!/bin/bash
# Why a pending job waits and where it could start now: the node states of its partition and every other uncharged
# partition (lrc-partitions) with enough usable idle nodes, cores per node and MaxTime for it. Read-only: it prints
# the scontrol command to move the job and never runs it.
# usage: lrc-pend-check JOBID
# Output, one fact per line (short enough for a phone; mdwatch pend_check shows the first 20 lines):
#   PART: idle=N alloc=N mixed=N unavailable=N (down=N drain=N) total=N pending_jobs=N
#   job J: N nodes x C cpus, limit T, reason R
#   could start now on P (idle=N): scontrol update JobId=J Partition=P Account=A
#   no other partition can start it now
# A job with a constraint (--constraint) gets a note: features of other partitions are not compared.
# Exits 2 for a job that is not pending or not found.
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
(( $# == 1 )) && [[ $1 =~ ^[0-9]+$ ]] || { usage >&2; exit 2; }
job=$1
row=$(squeue -h -j "$job" -o '%T|%P|%D|%l|%r' 2>/dev/null | head -n 1) || true
[[ -n $row ]] || lrc_die "job $job not found"
IFS='|' read -r state parts nodes limit reason <<< "$row"
[[ $state == PENDING ]] || lrc_die "job $job is $state, not pending"
detail=$(scontrol show job "$job" 2>/dev/null || true)
total_cpus=$(grep -o 'NumCPUs=[0-9]*' <<< "$detail" | head -n 1 | cut -d= -f2 || true)
[[ $total_cpus =~ ^[0-9]+$ ]] || lrc_die "cannot read NumCPUs of job $job"
cpus=$(( (total_cpus + nodes - 1) / nodes ))
features=$(grep -o 'Features=[^ ]*' <<< "$detail" | head -n 1 | cut -d= -f2 || true)

seconds() {
    awk -v t="$1" 'BEGIN {
        if (t !~ /^[0-9]/) { print 4e15; exit }
        d = 0; if (t ~ /-/) { split(t, a, "-"); d = a[1]; t = a[2] }
        n = split(t, h, ":"); s = 0
        if (n == 3) s = h[1] * 3600 + h[2] * 60 + h[3]; else if (n == 2) s = h[1] * 60 + h[2]; else s = h[1] * 60
        printf "%d\n", d * 86400 + s }'
}
want=$(seconds "$limit")

for part in ${parts//,/ }; do
    read -r idle alloc mixed unavailable total down drain <<< "$(lrc_node_counts "$part")"
    pending=$(squeue -h -t PD -p "$part" -o %i | wc -l)
    echo "$part: idle=$idle alloc=$alloc mixed=$mixed unavailable=$unavailable (down=$down drain=$drain) total=$total pending_jobs=$pending"
done
echo "job $job: $nodes nodes x $cpus cpus, limit $limit, reason $reason"
[[ -z $features || $features == "(null)" ]] || echo "job constraint: $features (not compared with other partitions)"

found=0
while read -r part account cores _ charged; do
    [[ $charged == no && " ${parts//,/ } " != *" $part "* ]] || continue
    (( cores >= cpus )) || continue
    maxtime=$(scontrol show partition "$part" | grep -o 'MaxTime=[^ ]*' | cut -d= -f2)
    (( want <= $(seconds "$maxtime") )) || continue
    read -r idle _ <<< "$(lrc_node_counts "$part")"
    (( idle >= nodes )) || continue
    echo "could start now on $part (idle=$idle): scontrol update JobId=$job Partition=$part Account=$account"
    found=1
done < <(lrc_partitions)
(( found )) || echo "no other partition can start it now"
