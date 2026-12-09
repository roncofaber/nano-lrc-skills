#!/bin/bash
# Your personal excluded-nodes list (LRC_PERSONAL_EXCLUDE_FILE), which every submitting tool adds to the group list:
# add nodes and keep them off your pending jobs at once, remove them, or list them. The group list is not touched.
# usage: lrc-exclude [-m REASON] [-n] NODE...   add nodes (a list or SLURM hostlist works too) and update pending jobs
#        lrc-exclude -r NODE...                 remove nodes from your list (pending jobs keep their exclusion)
#        lrc-exclude -l                         print your list
# Adding updates the ExcNodeList of each of your pending jobs (arrays as a whole) with scontrol; -n skips that.
# Prints one "updated JOBID" line per job changed.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2; }
file=${LRC_PERSONAL_EXCLUDE_FILE:?LRC_PERSONAL_EXCLUDE_FILE is not set}
mode=add reason="" pending=1
while getopts "m:nrl" opt; do
    case $opt in m) reason=$OPTARG ;; n) pending="" ;; r) mode=remove ;; l) mode=list ;; *) usage ;; esac
done
shift $((OPTIND - 1))
if [[ $mode == list ]]; then
    [[ -r $file ]] && cat "$file"
    exit 0
fi
(( $# )) || usage
nodes=$(for arg in "$@"; do lrc_hostnames "$arg"; done)
mkdir -p "$(dirname "$file")"
touch "$file"
if [[ $mode == remove ]]; then
    awk -v drop="$(paste -sd' ' <<< "$nodes")" 'BEGIN { n = split(drop, d, " "); for (i = 1; i <= n; i++) skip[d[i]] = 1 }
        { split($0, f, /[ \t#]/) } !(f[1] in skip)' "$file" > "$file.tmp"
    mv "$file.tmp" "$file"
    exit 0
fi
have=$(lrc_list_nodes "$file")
while read -r node; do
    grep -qx -- "$node" <<< "$have" || echo "$node  # $(date +%F) ${reason:-excluded by $USER}" >> "$file"
done <<< "$nodes"
[[ -n $pending ]] || exit 0
for job in $(squeue --me -h -t PD -o %F | sort -u); do
    current=$(scontrol show job -o "$job" | tr ' ' '\n' | sed -n 's/^ExcNodeList=//p' | head -n 1)
    cur=""
    [[ -n $current && $current != "(null)" ]] && cur=$(lrc_hostnames "$current")
    merged=$(printf '%s\n%s\n' "$cur" "$nodes" | awk 'NF && !seen[$0]++' | paste -sd,)
    [[ $merged == "$(paste -sd, <<< "$cur")" ]] && continue
    scontrol update JobId="$job" ExcNodeList="$merged" && echo "updated $job"
done
