#!/bin/bash
# Excluded-nodes registry: the shared group list (LRC_EXCLUDE_NODES_FILE) and your personal list
# (LRC_PERSONAL_EXCLUDE_FILE), which every submitting tool applies together. Entries carry partition, date, author,
# reason, evidence and a recheck-by date; removals go to LIST.history. Rechecks are lrc-node-bench A/B runs.
# usage: lrc-exclude add [-s] -m REASON [-e EVIDENCE] [-d DAYS] [-n] NODE...   add nodes, update your pending jobs
#        lrc-exclude remove [-s] -m REASON [-n] NODE...                      remove nodes, logged in the history, and
#                                                 take them out of your pending jobs' ExcNodeList unless still listed
#        lrc-exclude list [--tsv] [-d]            entries of both lists with age and status; -d only due ones; --tsv: no
#                                                 header, tab-separated NODE LAYER PARTITION RECHECK STATUS REASON
#        lrc-exclude apply                        merge every excluded node into your pending jobs' ExcNodeList
#                                                 (jobs pinned to nodes with sbatch -w are left alone)
#        lrc-exclude recheck [-x] [-q] [NODE...]  plan (or with -x submit) benches of due entries or the given nodes;
#                                                 -q queues them on busy nodes too (see below)
#        lrc-exclude housekeep                    collect finished rechecks, then submit due ones (for the timer)
#        lrc-exclude timer on|off                 systemd user timer running housekeep every 4 hours
# -n leaves pending jobs alone. -s targets the shared list and needs LRC_EDIT_SHARED=1, set only after the user agreed: it changes every member's
# jobs. DAYS defaults to LRC_RECHECK_DAYS. After a healthy recheck a personal entry is removed; a shared one is only
# proposed for removal (status "propose-remove"), or removed with LRC_AUTOREMOVE_SHARED=1. A result moves the recheck
# date on by DAYS, a recheck without a result by one day.
# A recheck is submitted only while the node and an unlisted reference node of its partition are both idle, with
# sbatch --deadline=LRC_RECHECK_DEADLINE (default now+30minutes); housekeep cancels recheck jobs still pending. With -q a
# node that is up but busy is queued too, against an unlisted node of its partition that is up, with
# --deadline=LRC_RECHECK_QUEUE_DEADLINE (default now+2days); housekeep leaves those pending and collects them later.
# Rechecks run for personal entries, for shared ones only with LRC_RECHECK_SHARED=1, and on charged partitions only
# with LRC_RECHECK_CHARGED=1 or LRC_ALLOW_CHARGED=1. Housekeeping prints only what it did, for its log.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$here/../../../lib/lrc.sh"
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2; }

shared=${LRC_EXCLUDE_NODES_FILE:-}
personal=${LRC_PERSONAL_EXCLUDE_FILE:?LRC_PERSONAL_EXCLUDE_FILE is not set}
state=${LRC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/nano-lrc-skills}
rechecks=$state/rechecks.tsv
proposals=$state/shared_proposals
days_default=${LRC_RECHECK_DAYS:-30}
today=$(date +%F)

# entries FILE LAYER: "LAYER NODE PARTITION ADDED BY RECHECK REASON EVIDENCE", tab-separated, "-" for empty; legacy
# free-text comments become the reason, with no dates
entries() {
    [[ -n $1 && -r $1 ]] || return 0
    awk -v layer="$2" '
        function kv(key,   m) {
            if (match(c, key "=\"[^\"]*\"")) return substr(c, RSTART + length(key) + 2, RLENGTH - length(key) - 3)
            if (match(c, key "=[^ ]*")) return substr(c, RSTART + length(key) + 1, RLENGTH - length(key) - 1)
            return "-"
        }
        function z(x) { return x == "" ? "-" : x }
        {
            line = $0; c = ""
            if (index(line, "#")) { c = substr(line, index(line, "#") + 1); line = substr(line, 1, index(line, "#") - 1) }
            n = split(line, nodes, /[ ,\t]+/)
            structured = (c ~ /(^| )recheck=/)
            for (i = 1; i <= n; i++) {
                if (nodes[i] == "") continue
                if (structured) print layer "\t" nodes[i] "\t" z(kv("partition")) "\t" z(kv("added")) "\t" z(kv("by")) "\t" z(kv("recheck")) "\t" z(kv("reason")) "\t" z(kv("evidence"))
                else { r = c; sub(/^ +/, "", r); print layer "\t" nodes[i] "\t-\t-\t-\t-\t" z(r) "\t-" }
            }
        }' "$1"
}
all_entries() { entries "$shared" shared; entries "$personal" personal; }
file_of() { if [[ $1 == shared ]]; then echo "$shared"; else echo "$personal"; fi; }

node_partition() {
    sinfo -h -N -n "$1" -o %P 2>/dev/null | tr -d '*' | grep -vxF -f <(tr ' ' '\n' <<< "${LRC_IGNORE_PARTITIONS:-}" | grep .) | head -n 1 || true
}

# entry_line NODE PARTITION ADDED BY RECHECK REASON EVIDENCE
entry_line() {
    printf '%s  # partition=%s added=%s by=%s recheck=%s reason="%s" evidence="%s"\n' \
        "$1" "${2:--}" "$3" "$4" "$5" "${6//\"/\'}" "${7//\"/\'}"
}

# edit FILE AWK_PROGRAM [awk -v args...]: rewrite FILE under a lock, keeping its permissions
edit() {
    local file=$1 prog=$2
    shift 2
    (
        flock 8
        awk "$@" "$prog" "$file" > "$file.tmp.$$"
        cat "$file.tmp.$$" > "$file"
        rm -f "$file.tmp.$$"
    ) 8>> "$file.lock"
}

drop_node() {   # drop_node FILE NODE
    edit "$1" '{ split($0, f, /[ \t#,]/) } f[1] != node' -v node="$2"
}

history() {     # history FILE ACTION NODE TEXT
    (umask 002; printf '%s %s %s by=%s %s\n' "$(date +%FT%T)" "$2" "$3" "$USER" "$4" >> "$1.history")
}

shared_ok() {
    [[ -n $shared ]] || lrc_die "no shared list configured (LRC_EXCLUDE_NODES_FILE)"
    [[ ${LRC_EDIT_SHARED:-} == 1 ]] || lrc_die "the shared list changes every member's jobs: get the user's OK, then set LRC_EDIT_SHARED=1"
}

apply_pending() {   # merge NODES (newline-separated) into the ExcNodeList of your pending jobs not pinned to nodes
    local nodes=$1 job info current cur merged
    for job in $(squeue --me -h -t PD -o %F | sort -u); do
        info=$(scontrol show job -o "$job" | tr ' ' '\n')
        [[ $(sed -n 's/^ReqNodeList=//p' <<< "$info" | head -n 1) =~ ^(|\(null\))$ ]] || continue
        current=$(sed -n 's/^ExcNodeList=//p' <<< "$info" | head -n 1)
        cur=""
        [[ -n $current && $current != "(null)" ]] && cur=$(lrc_hostnames "$current")
        merged=$(printf '%s\n%s\n' "$cur" "$nodes" | awk 'NF && !seen[$0]++' | paste -sd,)
        [[ $merged == "$(paste -sd, <<< "$cur")" ]] && continue
        scontrol update JobId="$job" ExcNodeList="$merged" && echo "updated $job"
    done
}

release_pending() {   # take NODES (newline-separated) that are on no list out of your pending jobs' ExcNodeList
    local drop job current cur kept
    drop=$(grep -vxF -f <({ lrc_excluded_nodes | tr ',' '\n'; echo x; } | grep .) <<< "$1" || true)
    [[ -n $drop ]] || return 0
    for job in $(squeue --me -h -t PD -o %F | sort -u); do
        current=$(scontrol show job -o "$job" | tr ' ' '\n' | sed -n 's/^ExcNodeList=//p' | head -n 1)
        [[ -n $current && $current != "(null)" ]] || continue
        cur=$(lrc_hostnames "$current")
        kept=$(grep -vxF -f <(printf '%s\n' "$drop") <<< "$cur" | paste -sd, || true)
        [[ $kept == "$(paste -sd, <<< "$cur")" ]] && continue
        scontrol update JobId="$job" ExcNodeList="$kept" && echo "updated $job"
    done
}

status_of() {   # status_of LAYER NODE RECHECK
    if [[ -s $rechecks ]] && awk -F'\t' -v n="$2" -v l="$1" '$1 == n && $2 == l {f = 1} END {exit !f}' "$rechecks"; then
        echo "rechecking"
    elif [[ $1 == shared && -s $proposals ]] && grep -q "^$2 " "$proposals"; then
        echo "propose-remove"
    elif [[ $3 == - || $3 < $today || $3 == "$today" ]]; then
        echo "due"
    else
        echo "ok"
    fi
}

cmd_add() {
    local layer=personal reason="" evidence="" days=$days_default pending=1 opt OPTIND=1 file node part nodes
    while getopts "sm:e:d:n" opt; do
        case $opt in s) layer=shared ;; m) reason=$OPTARG ;; e) evidence=$OPTARG ;; d) days=$OPTARG ;; n) pending="" ;; *) usage ;; esac
    done
    shift $((OPTIND - 1))
    (( $# )) && [[ -n $reason && $days =~ ^[0-9]+$ && " $* " != *" -"* ]] || usage
    [[ $layer == shared ]] && shared_ok
    file=$(file_of "$layer")
    mkdir -p "$(dirname "$file")"
    touch "$file"
    nodes=$(for a in "$@"; do lrc_hostnames "$a"; done)
    for node in $nodes; do
        [[ $(sinfo -h -N -n "$node" -o %N 2>/dev/null | head -n 1) == "$node" ]] || lrc_die "unknown node: $node"
    done
    for node in $nodes; do
        entries "$file" "$layer" | cut -f2 | grep -qx -- "$node" && drop_node "$file" "$node"
        part=$(node_partition "$node")
        (flock 8; entry_line "$node" "$part" "$today" "$USER" "$(date -d "+$days days" +%F)" "$reason" "$evidence" >> "$file") 8>> "$file.lock"
        history "$file" add "$node" "reason=\"$reason\" evidence=\"$evidence\""
    done
    [[ -z $pending ]] || apply_pending "$nodes"
}

cmd_remove() {
    local layer=personal reason="" pending=1 opt OPTIND=1 file node removed=""
    while getopts "sm:n" opt; do
        case $opt in s) layer=shared ;; m) reason=$OPTARG ;; n) pending="" ;; *) usage ;; esac
    done
    shift $((OPTIND - 1))
    (( $# )) && [[ -n $reason && " $* " != *" -"* ]] || usage
    [[ $layer == shared ]] && shared_ok
    file=$(file_of "$layer")
    for node in $(for a in "$@"; do lrc_hostnames "$a"; done); do
        entries "$file" "$layer" | cut -f2 | grep -qx -- "$node" || { echo "lrc-exclude: $node is not in the $layer list" >&2; continue; }
        drop_node "$file" "$node"
        history "$file" remove "$node" "reason=\"$reason\""
        [[ $layer == shared && -f $proposals ]] && sed -i "/^$node /d" "$proposals"
        removed+=$node$'\n'
    done
    [[ -z $pending || -z $removed ]] || release_pending "$removed"
    return 0
}

cmd_list() {
    local due="" tsv="" layer node part added by recheck reason evidence st age arg
    for arg in "$@"; do
        case $arg in -d) due=1 ;; --tsv) tsv=1 ;; *) usage ;; esac
    done
    if [[ -n $tsv ]]; then
        all_entries | while IFS=$'\t' read -r layer node part added by recheck reason evidence; do
            st=$(status_of "$layer" "$node" "$recheck")
            [[ -z $due || $st == due || $st == propose-remove ]] || continue
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$node" "$layer" "$part" "$recheck" "$st" "$(printf '%s' "$reason" | tr '\t\n' '  ')"
        done
        return 0
    fi
    {
        echo -e "LAYER\tNODE\tPARTITION\tADDED\tAGE_DAYS\tRECHECK\tSTATUS\tBY\tREASON"
        all_entries | while IFS=$'\t' read -r layer node part added by recheck reason evidence; do
            st=$(status_of "$layer" "$node" "$recheck")
            [[ -z $due || $st == due || $st == propose-remove ]] || continue
            age=-
            [[ $added != - ]] && age=$(( ($(date -d "$today" +%s) - $(date -d "$added" +%s)) / 86400 ))
            echo -e "$layer\t$node\t$part\t$added\t$age\t$recheck\t$st\t$by\t$reason"
        done
    } | column -t -s $'\t'
}

# reference node: an idle node of the partition that is on no exclusion list
reference_node() {    # reference_node PARTITION [up]: idle, or with "up" any node that is up
    local excluded
    excluded=$(lrc_excluded_nodes | tr ',' '\n')
    sinfo -h -N -p "$1" -o '%N %t' 2>/dev/null | awk -v up="${2:-}" '$2 == "idle" || (up && $2 ~ /^(mix|alloc|comp)$/) {print $1}' | sort -u | grep -vxF -f <({ printf '%s\n' "$excluded"; echo x; } | grep .) | head -n 1 || true
}

cmd_recheck() {
    local submit="" queue="" opt OPTIND=1 wanted layer node part added by recheck reason evidence st ref dir jobs charged
    local nstate deadline
    while getopts "xq" opt; do case $opt in x) submit=1 ;; q) queue=up ;; *) usage ;; esac; done
    shift $((OPTIND - 1))
    wanted=$(for a in "$@"; do lrc_hostnames "$a"; done)
    mkdir -p "$state"
    all_entries | while IFS=$'\t' read -r layer node part added by recheck reason evidence; do
        st=$(status_of "$layer" "$node" "$recheck")
        if [[ -n $wanted ]]; then
            grep -qx -- "$node" <<< "$wanted" || continue
            [[ $st == rechecking ]] && continue
        else
            [[ $st == due ]] || continue
            [[ $layer == personal || ${LRC_RECHECK_SHARED:-} == 1 ]] || continue
        fi
        [[ $part != - ]] || part=$(node_partition "$node")
        [[ -n $part ]] || { echo "skip $node: not in any partition now"; continue; }
        charged=$(lrc_partitions | awk -v p="$part" '$1 == p {print $5}')
        [[ -n $charged ]] || { echo "skip $node: no access to partition $part"; continue; }
        if [[ $charged == yes && ${LRC_RECHECK_CHARGED:-} != 1 && ${LRC_ALLOW_CHARGED:-} != 1 ]]; then
            echo "skip $node: $part is charged (set LRC_RECHECK_CHARGED=1 to recheck it)"
            continue
        fi
        nstate=$(sinfo -h -N -n "$node" -o %t 2>/dev/null | head -n 1)
        if [[ -n $queue ]]; then
            [[ $nstate =~ ^(idle|mix|alloc|comp)$ ]] || { echo "skip $node: not up (${nstate:-unknown})"; continue; }
        else
            [[ $nstate == idle ]] || { echo "skip $node: not idle"; continue; }
        fi
        ref=$(reference_node "$part" "$queue")
        [[ -n $ref ]] || { echo "skip $node: no ${queue:-idle} reference node in $part"; continue; }
        if [[ -z $submit ]]; then
            echo "would ${queue:+queue a }recheck $layer $node on $part against $ref"
            continue
        fi
        dir=$state/rechecks/$(date +%Y%m%dT%H%M%S)_$node
        deadline=${LRC_RECHECK_DEADLINE:-now+30minutes}
        [[ -z $queue ]] || deadline=${LRC_RECHECK_QUEUE_DEADLINE:-now+2days}
        jobs=$(LRC_ALLOW_CHARGED=1 LRC_BENCH_DEADLINE=$deadline bash "$here/node_bench.sh" submit "$part" "$node" "$ref" "$dir" | paste -sd,) || {
            echo "recheck $node: submission failed"; continue; }
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$node" "$layer" "$part" "$dir" "$jobs" "$today" "$ref" "${queue:+queued}" >> "$rechecks"
        echo "${queue:+queued }recheck $layer $node on $part against $ref: jobs $jobs"
    done
}

collect() {
    local node layer part dir jobs date ref queued states report line pct file keep=""
    [[ -s $rechecks ]] || return 0
    while IFS=$'\t' read -r node layer part dir jobs date ref queued; do
        states=$(squeue -h -j "$jobs" -o %T 2>/dev/null || true)
        if [[ -n $states ]] && { [[ $queued == queued ]] || grep -qv '^PENDING$' <<< "$states"; }; then
            keep+="$node"$'\t'"$layer"$'\t'"$part"$'\t'"$dir"$'\t'"$jobs"$'\t'"$date"$'\t'"$ref"$'\t'"$queued"$'\n'
            continue
        fi
        if [[ -n $states ]]; then
            scancel "${jobs//,/ }" 2>/dev/null || true
            echo "recheck of $node did not start; cancelled, retrying at the next pass"
            continue
        fi
        file=$(file_of "$layer")
        report=$(bash "$here/node_bench.sh" report "$dir" 2>/dev/null || true)
        line=$(awk -v n="$node" '$1 == n' <<< "$report")
        [[ -z $ref ]] || awk -v r="$ref" '$1 == r {f = 1} END {exit !f}' <<< "$report" || line=""
        pct=$(awk '{print $5}' <<< "$line")
        if [[ -z $line ]]; then
            bump "$file" "$node" 1 && history "$file" recheck-failed "$node" "dir=$dir"
            echo "recheck of $node produced no result ($dir); retrying tomorrow"
        elif [[ $line == *DEGRADED ]]; then
            bump "$file" "$node" "$days_default" && history "$file" still-degraded "$node" "pct=$pct dir=$dir"
            echo "$node still DEGRADED at $pct% of best; kept until $(date -d "+$days_default days" +%F)"
        elif [[ $layer == personal || ${LRC_AUTOREMOVE_SHARED:-} == 1 ]]; then
            drop_node "$file" "$node"
            history "$file" remove "$node" "reason=\"healthy recheck $pct% of best\" dir=$dir"
            echo "$node healthy at $pct% of best: removed from the $layer list"
        else
            mkdir -p "$state"
            echo "$node $today healthy $pct% of best ($dir)" >> "$proposals"
            bump "$file" "$node" "$days_default" 2>/dev/null || true
            echo "PROPOSE removing $node from the shared list: healthy at $pct% of best ($dir); needs the user's OK"
        fi
    done < "$rechecks"
    printf '%s' "$keep" > "$rechecks"
}

bump() {        # bump FILE NODE DAYS: move the recheck date (a legacy entry becomes structured, its comment the reason)
    [[ -w $1 ]] || return 1
    edit "$1" '{ split($0, f, /[ \t#,]/) }
        f[1] == node && /recheck=/ { sub(/recheck=[^ ]*/, "recheck=" d) }
        f[1] == node && !/recheck=/ { c = index($0, "#") ? substr($0, index($0, "#") + 1) : ""; sub(/^ +/, "", c); gsub(/"/, "\x27", c)
            $0 = node "  # partition=- added=- by=- recheck=" d " reason=\"" c "\" evidence=\"-\"" }
        { print }' \
        -v node="$2" -v d="$(date -d "+$3 days" +%F)"
}

cmd_timer() {
    local unit=$HOME/.config/systemd/user/lrc-exclude-housekeep
    case ${1:-} in
        on)
            mkdir -p "${unit%/*}" "$state"
            printf '[Unit]\nDescription=lrc-exclude housekeeping\n\n[Service]\nType=oneshot\nExecStart=%s housekeep\nStandardOutput=append:%s/housekeep.log\nStandardError=append:%s/housekeep.log\n' \
                "$(readlink -f "$0")" "$state" "$state" > "$unit.service"
            printf '[Unit]\nDescription=lrc-exclude housekeeping every 4 hours\n\n[Timer]\nOnCalendar=*-*-* 00/4:00:00\nRandomizedDelaySec=30min\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' > "$unit.timer"
            systemctl --user daemon-reload && systemctl --user enable --now lrc-exclude-housekeep.timer ;;
        off)
            systemctl --user disable --now lrc-exclude-housekeep.timer 2>/dev/null || true
            rm -f "$unit.service" "$unit.timer"
            systemctl --user daemon-reload ;;
        *) usage ;;
    esac
}

case ${1:-} in
    add) shift; cmd_add "$@" ;;
    remove) shift; cmd_remove "$@" ;;
    list) shift; cmd_list "$@" ;;
    apply) apply_pending "$(lrc_excluded_nodes | tr ',' '\n')" ;;
    recheck) shift; cmd_recheck "$@" ;;
    housekeep)
        # the timer may run on several login nodes: one housekeep at a time, or both submit the same recheck
        mkdir -p "$state"; exec 7> "$state/housekeep.lock"
        flock -n 7 || { echo "$(date +%FT%T) another housekeep is running"; exit 0; }
        collect | sed "s/^/$(date +%FT%T) /"
        [[ ${LRC_RECHECK_SUBMIT:-1} == 1 ]] && cmd_recheck -x | grep -v '^skip' | sed "s/^/$(date +%FT%T) /" || true ;;
    timer) shift; cmd_timer "$@" ;;
    *) usage ;;
esac
