#!/bin/bash
# Where a job can start now: one line per partition with usable idle nodes (exact "idle" state, minus the excluded
# nodes), the other node states, pending jobs and, on GPU partitions, GPUs free on idle or mixed nodes.
# usage: lrc-free-nodes [-t] [PART[,PART...]]
# Default: every uncharged partition you can submit to (lrc-partitions). Output, one line per partition:
#   PARTITION idle=N alloc=N mixed=N unavailable=N total=N pending_jobs=N [free_gpus=TYPE:N,...]
# -t prints the same as an aligned table with a header, for people.
# "unavailable" counts drained, down, reserved, idle* and excluded nodes. Reasons: sinfo -R -p PARTITION
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
table=""
[[ ${1:-} == -t ]] && { table=1; shift; }
if [[ -n ${1:-} ]]; then
    parts=$1
else
    parts=$(lrc_partitions | awk '$5 == "no" {print $1}' | paste -sd,) || exit 1
fi
excluded=$(lrc_excluded_nodes | tr ',' ' ') || exit 2
report() {
    for part in ${parts//,/ }; do
        pending=$(squeue -h -t PD -p "$part" -o %i | wc -l)
        read -r idle alloc mixed unavailable total _ <<< "$(lrc_node_counts "$part")"
        gpus=$(sinfo -h -N -p "$part" -O 'NodeList:60,StateCompact:20,Gres:60,GresUsed:80' | sort -u |
            awk -v excluded="$excluded" '
                BEGIN { n = split(excluded, list, " "); for (i = 1; i <= n; i++) skip[list[i]] = 1 }
                ($2 == "idle" || $2 ~ /^mix$/) && !($1 in skip) && $3 ~ /^gpu:/ {
                    split($3, have, ":"); split($4, used, /[:(]/)
                    free[have[2]] += have[3] - used[3]
                }
                END { for (t in free) printf "%s%s:%d", (g++ ? "," : ""), t, free[t] }')
        line="$part idle=$idle alloc=$alloc mixed=$mixed unavailable=$unavailable total=$total pending_jobs=$pending"
        [[ -z $gpus ]] || line="$line free_gpus=$gpus"
        echo "$line"
    done
}
if [[ -z $table ]]; then
    report
else
    { echo "PARTITION IDLE ALLOC MIXED UNAVAILABLE TOTAL PENDING_JOBS FREE_GPUS"
      report | sed -E 's/ [a-z_]+=/ /g'; } | column -t
fi
