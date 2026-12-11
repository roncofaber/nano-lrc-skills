#!/bin/bash
# A/B compute benchmark of suspect nodes against one known-good node of the same partition (assets/node_bench.sbatch,
# about a minute each), and a report that flags degraded nodes.
# usage: lrc-node-bench submit PARTITION SUSPECTS GOOD [DIR]   one job per suspect plus one for GOOD, outputs in DIR
#        lrc-node-bench pairs PARTITION NODES [DIR]              one two-node job per pair of NODES (a list,
#                                                               hostlist or job:JOBID), for faults between nodes
#        lrc-node-bench report [DIR]                            one line per benchmarked node, slowest first
# SUSPECTS is a node, a comma list, a SLURM hostlist, or job:JOBID for the nodes that job ran on (GOOD is skipped).
# DIR defaults to ./nodebench. submit prints one job ID per line; LRC_BENCH_DEADLINE (e.g. now+30minutes) is passed as
# sbatch --deadline, so jobs that cannot start in time are removed.
# Report lines: NODE PARTITION RANKS TIMESTEPS_PER_S PERCENT_OF_BEST [DEGRADED]. DEGRADED means more than 25% below
# the best node of the same partition in DIR: add it to your excluded-nodes list. Account and QOS come from
# lrc-partitions, the LAMMPS module from MODULE or LRC_LAMMPS_MODULE (etc/site.conf).
# A two-node run of the small benchmark is dominated by communication, so a bad link or adapter slows every pair it
# is in. The report then adds "pairs: NODE PAIRS MEDIAN_TIMESTEPS_PER_S PERCENT_OF_BEST [SLOW_PAIRS]" lines, where
# SLOW_PAIRS marks a node whose median pair runs more than 25% below the best node's: exclude that node, release the
# others.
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
case ${1:-} in
    pairs)
        (( $# >= 3 )) || { usage >&2; exit 2; }
        part=$2 dir=${4:-nodebench}
        mapfile -t nodes < <(lrc_hostnames "$(node_list "$3")")
        (( ${#nodes[@]} >= 3 )) || lrc_die "pairs needs at least three nodes to tell a bad node from its partner"
        read -r _ account _ qos _ < <(lrc_partition "$part") || exit 2
        mkdir -p "$dir"
        for (( i = 0; i < ${#nodes[@]}; i++ )); do
            for (( j = i + 1; j < ${#nodes[@]}; j++ )); do
                sbatch --parsable ${LRC_BENCH_DEADLINE:+--deadline="$LRC_BENCH_DEADLINE"} -p "$part" -A "$account" -q "$qos" -N 2 \
                    -w "${nodes[i]},${nodes[j]}" --chdir="$dir" --output="nodebench-pair-%j.out" \
                    --export="ALL,MODULE=${MODULE:-$LRC_LAMMPS_MODULE}" "$here/../assets/node_bench.sbatch"
            done
        done ;;
    submit)
        (( $# >= 4 )) || { usage >&2; exit 2; }
        part=$2 good=$4 dir=${5:-nodebench}
        list=$(node_list "$3")
        suspects=$(lrc_hostnames "$list" | grep -vx -- "$good" || true)
        [[ -n $suspects ]] || lrc_die "no suspect nodes besides $good"
        read -r _ account _ qos _ < <(lrc_partition "$part") || exit 2
        mkdir -p "$dir"
        for node in $suspects "$good"; do
            sbatch --parsable ${LRC_BENCH_DEADLINE:+--deadline="$LRC_BENCH_DEADLINE"} -p "$part" -A "$account" -q "$qos" -w "$node" --chdir="$dir" --output="nodebench-%N-%j.out" \
                --export="ALL,MODULE=${MODULE:-$LRC_LAMMPS_MODULE}" "$here/../assets/node_bench.sbatch"
        done ;;
    report)
        dir=${2:-nodebench}
        grep -qs '^NODE\(BENCH\|PAIR\) .* [0-9]' "$dir"/nodebench-*.out ||
            lrc_die "no benchmark results in $dir yet (jobs pending, running or failed: see its nodebench-*.out)" 1
        cat "$dir"/nodebench-*.out | awk '$1 == "NODEBENCH" && $5 != "" {
                node[NR] = $2; part[NR] = $3; ranks[NR] = $4; rate[NR] = $5
                if ($5 > best[$3]) best[$3] = $5
            }
            END {
                for (i in node) {
                    pct = 100 * rate[i] / best[part[i]]
                    printf "%s %s %s %s %.0f%s\n", node[i], part[i], ranks[i], rate[i], pct, (pct < 75 ? " DEGRADED" : "")
                }
            }' | sort -k5,5n
        cat "$dir"/nodebench-*.out | awk '$1 == "NODEPAIR" && $5 != "" {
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
                    printf "pairs: %s %d %.1f %.0f%s\n", x, cnt[x], med[x], pct, (pct < 75 ? " SLOW_PAIRS" : "")
                }
            }' | sort -k5,5n ;;
    *) usage >&2; exit 2 ;;
esac
