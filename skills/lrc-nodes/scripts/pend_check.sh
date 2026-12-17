#!/bin/bash
# Why a pending job waits and where it could start now: the node states of its partition and every other uncharged
# partition (lrc-partitions) with enough usable idle nodes, cores per node, memory per node, matching GPUs and
# MaxTime for it. Read-only: it prints the scontrol command to move the job and never runs it.
# usage: lrc-pend-check JOBID
#        lrc-pend-check --move [-n] [-t TIME] JOBID PART[:PART...]   move the job to the first listed partition that can start it
# Output, one fact per line (short enough for a phone; mdwatch pend_check shows the first 20 lines):
#   PART: idle=N alloc=N mixed=N unavailable=N (down=N drain=N) total=N pending_jobs=N
#   job J: N nodes x C cpus, limit T, reason R
#   could start now on P (idle=N): scontrol update JobId=J Partition=P Account=A QOS=Q
#   no other partition can start it now
# Moves are offered only for the reasons Resources, Priority, ReqNodeNotAvail and Partition*; any other reason prints
# "a move will not help: REASON". A job with a reservation ("reserved: NAME") or a constraint ("check features: ...")
# gets no move line. Partitions in LRC_BIGMEM_PARTITIONS are offered, marked (bigmem), only when no other fits.
# A memory request equal to the partition default (DefMemPerNode, or DefMemPerCPU x cpus) counts as not requested.
# A candidate is skipped when its QOS caps the job: MaxWall below the time limit, or the per-job node or cpu limit (MaxTRESPerJob)
# below the job's nodes or total cpus; one sacctmgr call per QOS. Group limits (GrpTRES) are not checked. Exits 2 for a job that is not pending or not found.
# --move acts only for the reasons Resources and Priority, and only when the job's own estimated start is unknown or more
# than LRC_MOVE_AFTER minutes away (default 30). A target needs LRC_MOVE_MARGIN idle usable nodes beyond the job's
# (default 1) and must be uncharged; a job pinned to nodes (ReqNodeList, sbatch -w) is never moved; a constraint its nodes lack and a MinCPUsNode above its cores are cleared. It
# prints "moved JOBID from OLD to NEW (idle=N)", with -n "would move ..." and no change, or why it did not move.
# -t TIME (SLURM format, e.g. 10-00:00:00) also raises the time limit to TIME when the target's MaxTime and QOS MaxWall allow it.
# When the job's own partition has enough idle nodes but a reservation starting before the job could end covers too
# many of them (e.g. a maintenance window), it prints "reservation R at T blocks this job: it would start now with
# --time <= X" and the scontrol command, with X LRC_RES_MARGIN minutes (default 15) before the reservation. --move
# applies it, before trying other partitions, to a job whose comment holds shrink=ok (self-stopping segments) when X is
# at least LRC_SHRINK_MIN minutes (default 60): "shortened JOBID to X (reservation R at T)".
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
move="" dry="" move_time=""
if [[ ${1:-} == --move ]]; then
    shift
    while [[ ${1:-} == -n || ${1:-} == -t ]]; do
        if [[ $1 == -n ]]; then dry=1; shift
        else [[ ${2:-} =~ ^[0-9][0-9:-]*$ ]] || { usage >&2; exit 2; }; move_time=$2; shift 2; fi
    done
    (( $# == 2 )) && [[ $2 =~ ^[A-Za-z0-9_:-]+$ ]] || { usage >&2; exit 2; }
    move=${2//:/ }
    set -- "$1"
fi
(( $# == 1 )) && [[ $1 =~ ^[0-9]+(_[0-9]+)?$ ]] || { usage >&2; exit 2; }
job=$1
rows=$(squeue -h -j "$job" -o '%T|%P|%D|%l|%r' 2>/dev/null) || true
[[ -n $rows ]] || lrc_die "job $job not found"
row=$(awk -F'|' '$1 == "PENDING" { print; exit }' <<< "$rows")
[[ -n $row ]] || lrc_die "job $job is $(head -n 1 <<< "$rows" | cut -d'|' -f1), not pending"
IFS='|' read -r _ parts nodes limit reason <<< "$row"
detail=$(scontrol show job "$job" 2>/dev/null | awk 'NR > 1 && /^JobId=/ { exit } 1' || true)
field() { grep -o "$1=[^ ]*" <<< "$detail" | head -n 1 | cut -d= -f2- || true; }
total_cpus=$(field NumCPUs)
[[ $total_cpus =~ ^[0-9]+$ ]] || lrc_die "cannot read NumCPUs of job $job"
cpus=$(( (total_cpus + nodes - 1) / nodes ))
features=$(field Features); [[ $features != "(null)" ]] || features=""
reservation=$(field Reservation); [[ $reservation != "(null)" ]] || reservation=""

mb() {
    awk -v v="$1" 'BEGIN { n = v + 0; u = toupper(substr(v, length(v))); if (u == "K") n /= 1024; else if (u == "G") n *= 1024; else if (u == "T") n *= 1048576
        printf "%d\n", n }'
}
seconds() {
    awk -v t="$1" 'BEGIN {
        if (t !~ /^[0-9]/) { print 4e15; exit }
        d = 0; if (t ~ /-/) { split(t, a, "-"); d = a[1]; t = a[2] }
        n = split(t, h, ":"); s = 0
        if (n == 3) s = h[1] * 3600 + h[2] * 60 + h[3]; else if (n == 2) s = h[1] * 60 + h[2]; else s = h[1] * 60
        printf "%d\n", d * 86400 + s }'
}
want=$(seconds "$limit")
need_mem=0
if [[ -n $(field MinMemoryNode) ]]; then need_mem=$(mb "$(field MinMemoryNode)")
elif [[ -n $(field MinMemoryCPU) ]]; then need_mem=$(( $(mb "$(field MinMemoryCPU)") * cpus )); fi
if (( need_mem > 0 )); then
    for part in ${parts//,/ }; do
        pdetail=$(scontrol show partition "$part" 2>/dev/null || true)
        def_node=$(grep -o 'DefMemPerNode=[0-9]*' <<< "$pdetail" | cut -d= -f2 || true)
        def_cpu=$(grep -o 'DefMemPerCPU=[0-9]*' <<< "$pdetail" | cut -d= -f2 || true)
        for def in "${def_node:-}" "$(( ${def_cpu:-0} * cpus ))"; do
            [[ -n $def ]] && (( def > 0 )) && (( need_mem - def <= 1024 && def - need_mem <= 1024 )) && need_mem=0
        done
    done
fi
job_gpu=$(grep -oiE 'gpu(:[A-Za-z0-9_-]+)?(:[0-9]+)?' <<< "$(field TresPerNode)$(field Gres)$(field TresPerJob)" | head -n 1 || true)
job_gpu_type=$(awk -F: '$2 !~ /^[0-9]+$/ { print tolower($2) }' <<< "$job_gpu")

for part in ${parts//,/ }; do
    if counts=$(lrc_node_counts "$part"); then
        read -r idle alloc mixed unavailable total down drain <<< "$counts"
        pending=$(squeue -h -t PD -p "$part" -o %i | wc -l)
        echo "$part: idle=$idle alloc=$alloc mixed=$mixed unavailable=$unavailable (down=$down drain=$drain) total=$total pending_jobs=$pending"
    else
        echo "$part: counts unavailable (sinfo failed)"
    fi
done
echo "job $job: $nodes nodes x $cpus cpus, limit $limit, reason $reason"

case $reason in
    Resources|Priority) ;;
    ReqNodeNotAvail*|Partition*) [[ -z $move ]] || { echo "not moved: reason $reason"; exit 0; } ;;
    *) echo "a move will not help: $reason"; exit 0 ;;
esac
[[ -z $reservation ]] || { echo "reserved: $reservation"; exit 0; }

# Future reservations that leave too few idle nodes outside them for the job's whole time limit.
blocked_by() {
    local part=$1 now idle_nodes res_lines line name start_s nodes_r free earliest="" ename=""
    now=$(date +%s)
    idle_nodes=$(sinfo -h -p "$part" -t idle -o %N | xargs -r -n 1 scontrol show hostnames 2>/dev/null | sort -u)
    (( $(grep -c . <<< "$idle_nodes") >= nodes )) || return 1
    res_lines=$(scontrol show res -o 2>/dev/null) || return 1
    free=$idle_nodes
    while read -r line; do
        [[ -n $line ]] || continue
        name=$(grep -o 'ReservationName=[^ ]*' <<< "$line" | cut -d= -f2)
        start_s=$(date -d "$(grep -o 'StartTime=[^ ]*' <<< "$line" | cut -d= -f2)" +%s 2>/dev/null) || continue
        (( start_s > now && start_s < now + want )) || continue
        nodes_r=$(scontrol show hostnames "$(grep -o ' Nodes=[^ ]*' <<< "$line" | cut -d= -f2)" 2>/dev/null | sort -u)
        [[ -n $(comm -12 <(echo "$free") <(echo "$nodes_r")) ]] || continue
        free=$(comm -23 <(echo "$free") <(echo "$nodes_r"))
        if [[ -z $earliest ]] || (( start_s < earliest )); then earliest=$start_s ename=$name; fi
    done <<< "$res_lines"
    [[ -n $earliest ]] && (( $(grep -c . <<< "$free") < nodes )) || return 1
    res_name=$ename res_start=$(date -d "@$earliest" +%Y-%m-%dT%H:%M)
    res_minutes=$(( (earliest - now) / 60 - ${LRC_RES_MARGIN:-15} ))
    res_time=$(printf '%d-%02d:%02d:00' $((res_minutes / 1440)) $((res_minutes % 1440 / 60)) $((res_minutes % 60)))
}
for part in ${parts//,/ }; do
    blocked_by "$part" || continue
    echo "reservation $res_name at $res_start blocks this job: it would start now with --time <= $res_time" \
        "(scontrol update JobId=$job TimeLimit=$res_time)"
    if [[ -n $move ]] && [[ $(field Comment) =~ (^|[:,])shrink=ok(,|$) ]] && (( res_minutes >= ${LRC_SHRINK_MIN:-60} )); then
        if [[ -n $dry ]]; then echo "would shorten $job to $res_time (reservation $res_name at $res_start)"; exit 0; fi
        scontrol update JobId="$job" TimeLimit="$res_time" || lrc_die "shortening $job failed" 1
        echo "shortened $job to $res_time (reservation $res_name at $res_start)"
        exit 0
    fi
    break
done
[[ -z $features || -n $move ]] || { echo "check features: $features"; exit 0; }
margin=0
if [[ -n $move ]]; then
    pinned=$(field ReqNodeList)
    [[ -z $pinned || $pinned == "(null)" ]] || { echo "not moved: pinned to $pinned"; exit 0; }
    margin=${LRC_MOVE_MARGIN:-1}
    start=$(squeue -h --start -j "$job" -o %S 2>/dev/null | head -n 1 || true)
    if [[ $start =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T ]] && start_s=$(date -d "$start" +%s 2>/dev/null) &&
            (( start_s - $(date +%s) <= ${LRC_MOVE_AFTER:-30} * 60 )); then
        echo "not moved: estimated to start on $parts at $start"; exit 0
    fi
fi

fits() {
    local part=$1 gres mem maxtime
    maxtime=$(scontrol show partition "$part" | grep -o 'MaxTime=[^ ]*' | cut -d= -f2)
    (( want <= $(seconds "$maxtime") )) || return 1
    gres=$(sinfo -h -p "$part" -o %G | tr '\n' ' ')
    if [[ -z $job_gpu ]]; then [[ $gres != *gpu* ]] || return 1
    else
        [[ $gres == *gpu* ]] || return 1
        [[ -z $job_gpu_type || ${gres,,} == *"gpu:$job_gpu_type"* ]] || return 1
    fi
    mem=$(sinfo -h -p "$part" -o %m | tr -d '+' | sort -n | head -n 1)
    (( ${mem:-0} >= need_mem )) || return 1
    counts=$(lrc_node_counts "$part") || return 1
    read -r idle _ <<< "$counts"
    (( idle >= nodes + margin ))
}
declare -A qos_limits
qos_ok() {
    local qos=$1 row wall tres
    if [[ -z ${qos_limits[$qos]+x} ]]; then
        qos_limits[$qos]=$(sacctmgr -nP show qos "$qos" format=MaxWall,MaxTRESPerJob 2>/dev/null | head -n 1 || true)
    fi
    row=${qos_limits[$qos]}
    IFS='|' read -r wall tres <<< "$row"
    [[ -z $wall ]] || (( want <= $(seconds "$wall") )) || return 1
    awk -v t="$tres" -v nodes="$nodes" -v cpus="$total_cpus" 'BEGIN {
        n = split(t, a, ",")
        for (i = 1; i <= n; i++) { split(a[i], kv, "="); if (kv[1] == "node" && nodes + 0 > kv[2]) exit 1; if (kv[1] == "cpu" && cpus + 0 > kv[2]) exit 1 }
    }'
}
if [[ -n $move ]]; then
    mincpus=$(field MinCPUsNode)
    available=$(lrc_partitions)
    for part in $move; do
        read -r _ account cores qos charged < <(awk -v p="$part" '$1 == p' <<< "$available") || continue
        [[ $charged == no && " ${parts//,/ } " != *" $part "* ]] || continue
        (( cores >= cpus )) && fits "$part" && qos_ok "$qos" || continue
        upd=(scontrol update JobId="$job" Partition="$part" Account="$account" QOS="$qos")
        [[ -z $features ]] || sinfo -h -p "$part" -o %f | tr ',&|' '\n\n\n' | grep -qxF -- "$features" || upd+=(Features=)
        [[ $mincpus =~ ^[0-9]+$ ]] && (( mincpus > cores )) && upd+=(MinCPUsNode=1)
        if [[ -n $move_time ]] && (( $(seconds "$move_time") > want )); then
            maxtime=$(scontrol show partition "$part" | grep -o 'MaxTime=[^ ]*' | cut -d= -f2)
            IFS='|' read -r wall _ <<< "${qos_limits[$qos]}"
            (( $(seconds "$move_time") <= $(seconds "$maxtime") )) && { [[ -z $wall ]] || (( $(seconds "$move_time") <= $(seconds "$wall") )); } \
                && upd+=(TimeLimit="$move_time")
        fi
        if [[ -n $dry ]]; then echo "would move $job from $parts to $part (idle=$idle): ${upd[*]}"; exit 0; fi
        "${upd[@]}" || lrc_die "move of $job to $part failed" 1
        echo "moved $job from $parts to $part (idle=$idle)"
        exit 0
    done
    echo "not moved: no listed partition can start it now"
    exit 0
fi
found=0 bigmem=()
while read -r part account cores qos charged; do
    [[ $charged == no && " ${parts//,/ } " != *" $part "* ]] || continue
    (( cores >= cpus )) || continue
    fits "$part" || continue
    qos_ok "$qos" || continue
    line="scontrol update JobId=$job Partition=$part Account=$account QOS=$qos"
    if [[ " ${LRC_BIGMEM_PARTITIONS:-} " == *" $part "* ]]; then
        bigmem+=("could start now on $part (bigmem) (idle=$idle): $line"); line=""
    else
        echo "could start now on $part (idle=$idle): $line"; found=1
    fi
done < <(lrc_partitions)
(( found )) || (( ${#bigmem[@]} == 0 )) || { printf '%s\n' "${bigmem[@]}"; found=1; }
(( found )) || echo "no other partition can start it now"
