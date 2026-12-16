#!/bin/bash
# A/B compute benchmark of suspect nodes against one known-good node of the same partition (assets/node_bench.sbatch,
# about a minute each), and a report that flags degraded nodes.
# usage: lrc-node-bench submit PARTITION SUSPECTS GOOD [DIR]   one job per suspect plus one for GOOD, outputs in DIR
#        lrc-node-bench pairs PARTITION NODES [DIR]              one two-node job per pair of NODES (a list,
#                                                               hostlist or job:JOBID), for faults between nodes
#        lrc-node-bench report [DIR] [--clear]                  one line per benchmarked node, slowest first
# SUSPECTS is a node, a comma list, a SLURM hostlist, or job:JOBID for the nodes that job ran on (GOOD is skipped).
# DIR defaults to ./nodebench. A node that is not in PARTITION is benched in its first partition you can use (sinfo),
# with a note: compare it with a good node of that partition. A failed submission is reported for its node and the
# others still go in; the exit status is then 1. submit prints one job ID per line; LRC_BENCH_DEADLINE (e.g. now+30minutes) is passed as
# sbatch --deadline, so jobs that cannot start in time are removed.
# Report lines: NODE PARTITION RANKS TIMESTEPS_PER_S PERCENT_OF_BEST [DEGRADED]. DEGRADED means more than
# LRC_BENCH_DEGRADED_PCT (default 25) percent below
# the best node of the same partition in DIR: add it to your excluded-nodes list. Account and QOS come from
# lrc-partitions, the LAMMPS module from MODULE or LRC_LAMMPS_MODULE (etc/site.conf).
# A two-node run of the small benchmark is dominated by communication, so a bad link or adapter slows every pair it
# is in. The report then adds "pairs: NODE PAIRS MEDIAN_TIMESTEPS_PER_S PERCENT_OF_BEST [SLOW_PAIRS]" lines, where
# SLOW_PAIRS marks a node whose median pair runs more than LRC_BENCH_SLOW_PAIRS_PCT (default 15) percent below the
# best node's: exclude that node, release the others. A pair whose run failed (e.g. an ORTE launch failure) counts
# against both nodes: FAILED_PAIRS marks a node in at least LRC_BENCH_FAILED_PAIRS (default 2) failed pairs, and
# "failed=N" follows its line. --clear then clears, in mdwatch (`mdwatch nodes clear --by bench`), every mdwatch suspect
# benched in DIR whose lines carry no flag, with DIR and its percent of best as the reason. In a multi-node MPI job the slowest node gates every rank, so a
# node 15% slow costs the whole job 15%.
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$here/../../../lib/lrc.sh"
node_list() {
    local list=$1
    if [[ $1 == job:* ]]; then
        list=$(sacct -n -X -j "${1#job:}" -o NodeList%2000 | head -n 1 | tr -d ' ')
        [[ -n $list && $list != "None"* ]] || lrc_die "no nodes recorded for job ${1#job:}"
    fi
    printf '%s\n' "$list"
}
failed=0
submit_one() {  # PARTITION NODES OUTPUT [SBATCH OPTIONS...]: one benchmark job; report a failure and go on
    local part=$1 nodes=$2 out=$3 line err
    shift 3
    if ! line=$(lrc_partition "$part" 2>&1); then
        echo "$(basename "$0"): $nodes: not submitted: ${line#*: }" >&2; failed=1; return 0
    fi
    read -r _ account _ qos _ <<< "$line"
    { err=$(sbatch --parsable ${LRC_BENCH_DEADLINE:+--deadline="$LRC_BENCH_DEADLINE"} -p "$part" -A "$account" -q "$qos" \
            -w "$nodes" --chdir="$dir" --output="$out" "$@" --export="ALL,MODULE=${MODULE:-$LRC_LAMMPS_MODULE}" \
            "$here/../assets/node_bench.sbatch" 2>&1 >&3); } 3>&1 && { [[ -z $err ]] || echo "$err" >&2; return 0; }
    echo "$(basename "$0"): $nodes: sbatch failed: ${err##*$'\n'}" >&2
    failed=1
}
node_partition() {  # NODE PARTITION: PARTITION if NODE is in it, else the node's first partition you can use
    local in mine
    in=$(sinfo -h -N -n "$1" -o %P 2>/dev/null | tr -d '*' | sort -u)
    if [[ -z $in ]] || grep -qx -- "$2" <<< "$in"; then echo "$2"; return; fi
    mine=$(lrc_partitions | awk '{print $1}')
    in=$(grep -xF -f <(echo "$mine") <<< "$in" | head -n 1 || true)
    echo "${in:-$2}"
}
case ${1:-} in
    pairs)
        (( $# >= 3 )) || { usage >&2; exit 2; }
        part=$2 dir=${4:-nodebench}
        mapfile -t nodes < <(lrc_hostnames "$(node_list "$3")")
        (( ${#nodes[@]} >= 3 )) || lrc_die "pairs needs at least three nodes to tell a bad node from its partner"
        lrc_partition "$part" >/dev/null || exit 2
        mkdir -p "$dir"
        for (( i = 0; i < ${#nodes[@]}; i++ )); do
            for (( j = i + 1; j < ${#nodes[@]}; j++ )); do
                submit_one "$part" "${nodes[i]},${nodes[j]}" "nodebench-pair-%j.out" -N 2
            done
        done
        exit "$failed" ;;
    submit)
        (( $# >= 4 )) || { usage >&2; exit 2; }
        part=$2 good=$4 dir=${5:-nodebench}
        list=$(node_list "$3")
        suspects=$(lrc_hostnames "$list" | grep -vx -- "$good" || true)
        [[ -n $suspects ]] || lrc_die "no suspect nodes besides $good"
        lrc_partition "$part" >/dev/null || exit 2
        mkdir -p "$dir"
        for node in $suspects "$good"; do
            np=$(node_partition "$node" "$part")
            [[ $np == "$part" ]] || echo "$(basename "$0"): $node is in $np, not $part: benched there" >&2
            submit_one "$np" "$node" "nodebench-%N-%j.out"
        done
        exit "$failed" ;;
    report)
        shift
        clear=0 args=()
        for a in "$@"; do [[ $a == --clear ]] && clear=1 || args+=("$a"); done
        dir=${args[0]:-nodebench}
        grep -qs '^NODE\(BENCH\|PAIR\) .* [0-9]' "$dir"/nodebench-*.out ||
            lrc_die "no benchmark results in $dir yet (jobs pending, running or failed: see its nodebench-*.out)" 1
        degraded=${LRC_BENCH_DEGRADED_PCT:-25} slow_pairs=${LRC_BENCH_SLOW_PAIRS_PCT:-15} failed_pairs=${LRC_BENCH_FAILED_PAIRS:-2}
        [[ $degraded =~ ^[0-9]+$ && $slow_pairs =~ ^[0-9]+$ && $failed_pairs =~ ^[0-9]+$ ]] ||
            lrc_die "LRC_BENCH_DEGRADED_PCT, LRC_BENCH_SLOW_PAIRS_PCT and LRC_BENCH_FAILED_PAIRS must be whole numbers" 2
        out=$({
        cat "$dir"/nodebench-*.out | awk -v cut=$((100 - degraded)) '$1 == "NODEBENCH" && $5 == "failed" { print $2, $3, $4, "failed"; next }
            $1 == "NODEBENCH" && $5 != "" {
                node[NR] = $2; part[NR] = $3; ranks[NR] = $4; rate[NR] = $5
                if ($5 > best[$3]) best[$3] = $5
            }
            END {
                for (i in node) {
                    pct = 100 * rate[i] / best[part[i]]
                    printf "%s %s %s %s %.0f%s\n", node[i], part[i], ranks[i], rate[i], pct, (pct < cut ? " DEGRADED" : "")
                }
            }' | sort -k5,5n
        cat "$dir"/nodebench-*.out | awk -v cut=$((100 - slow_pairs)) -v fcut="$failed_pairs" '$1 == "NODEPAIR" && $5 == "failed" {
                n = split($2, p, ","); for (i = 1; i <= n; i++) { fail[p[i]]++; part[p[i]] = $3 }; next
            }
            $1 == "NODEPAIR" && $5 != "" {
                n = split($2, p, ",")
                for (i = 1; i <= n; i++) { k = ++cnt[p[i]]; r[p[i], k] = $5; part[p[i]] = $3 }
            }
            END {
                for (x in cnt) {
                    m = cnt[x]
                    for (i = 1; i <= m; i++) v[i] = r[x, i]
                    for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (v[j] < v[i]) { t = v[i]; v[i] = v[j]; v[j] = t }
                    med[x] = (m % 2) ? v[(m + 1) / 2] : (v[m / 2] + v[m / 2 + 1]) / 2
                    if (med[x] > best[part[x]]) best[part[x]] = med[x]
                }
                for (x in cnt) {
                    pct = 100 * med[x] / best[part[x]]
                    printf "pairs: %s %d %.1f %.0f%s%s%s\n", x, cnt[x], med[x], pct, (pct < cut ? " SLOW_PAIRS" : ""),
                        (fail[x] >= fcut && fcut > 0 ? " FAILED_PAIRS" : ""), (fail[x] ? " failed=" fail[x] : "")
                }
                for (x in fail) if (!(x in cnt)) printf "pairs: %s 0 - 0 FAILED_PAIRS failed=%d\n", x, fail[x]
            }' | sort -k5,5n
        })
        printf '%s\n' "$out"
        ((clear)) || exit 0
        command -v mdwatch > /dev/null || lrc_die "--clear needs mdwatch on PATH" 1
        where=$(readlink -f "$dir")
        suspects=$(mdwatch nodes --json | python3 -c 'import json, sys; print("\n".join(s["node"] for s in json.load(sys.stdin)["suspects"]))')
        cleared=0 benched=0
        while read -r node; do
            [[ -n $node ]] || continue
            lines=$(awk -v n="$node" '($1 == "pairs:" ? $2 : $1) == n' <<< "$out")
            [[ -n $lines ]] || continue
            benched=$((benched + 1))
            grep -q 'DEGRADED\|SLOW_PAIRS\|FAILED_PAIRS\|failed' <<< "$lines" && continue
            pct=$(awk '{print ($1 == "pairs:" ? $5 "% of best in pairs" : $5 "% of best")}' <<< "$lines" | paste -sd, -)
            mdwatch nodes clear "$node" --by bench -m "lrc-node-bench $where: $pct" && echo "cleared in mdwatch: $node ($pct)" &&
                cleared=$((cleared + 1))
        done <<< "$suspects"
        echo "mdwatch: cleared $cleared of $benched benched suspects ($(grep -c . <<< "$suspects") suspects in all)" ;;
    *) usage >&2; exit 2 ;;
esac
