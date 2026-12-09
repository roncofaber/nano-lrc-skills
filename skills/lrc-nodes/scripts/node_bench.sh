#!/bin/bash
# A/B compute benchmark of suspect nodes against one known-good node of the same partition (assets/node_bench.sbatch,
# about a minute each), and a report that flags degraded nodes.
# usage: lrc-node-bench submit PARTITION SUSPECTS GOOD [DIR]   one job per suspect plus one for GOOD, outputs in DIR
#        lrc-node-bench report [DIR]                            one line per benchmarked node, slowest first
# SUSPECTS is a node, a comma list, a SLURM hostlist, or job:JOBID for the nodes that job ran on (GOOD is skipped).
# DIR defaults to ./nodebench. submit prints one job ID per line; LRC_BENCH_DEADLINE (e.g. now+30minutes) is passed as
# sbatch --deadline, so jobs that cannot start in time are removed.
# Report lines: NODE PARTITION RANKS TIMESTEPS_PER_S PERCENT_OF_BEST [DEGRADED]. DEGRADED means more than 25% below
# the best node of the same partition in DIR: add it to your excluded-nodes list. Account and QOS come from
# lrc-partitions, the LAMMPS module from MODULE or LRC_LAMMPS_MODULE (etc/site.conf).
set -euo pipefail
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; }
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$here/../../../lib/lrc.sh"
case ${1:-} in
    submit)
        (( $# >= 4 )) || { usage >&2; exit 2; }
        part=$2 good=$4 dir=${5:-nodebench}
        if [[ $3 == job:* ]]; then
            list=$(sacct -n -X -j "${3#job:}" -o NodeList%2000 | head -n 1 | tr -d ' ')
            [[ -n $list && $list != "None"* ]] || lrc_die "no nodes recorded for job ${3#job:}"
        else
            list=$3
        fi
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
        grep -qs '^NODEBENCH .* [0-9]' "$dir"/nodebench-*.out ||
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
            }' | sort -k5,5n ;;
    *) usage >&2; exit 2 ;;
esac
