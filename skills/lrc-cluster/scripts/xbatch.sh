#!/bin/bash
# sbatch that keeps jobs off the excluded nodes (lrc-excluded-nodes) and, when the command line names a partition
# (-p/--partition) but no account, adds that partition's account and QOS from lrc-partitions.
# usage: lrc-xbatch [sbatch options] SCRIPT [args]
# A charged partition is refused unless LRC_ALLOW_CHARGED=1. Prints sbatch's output; exits with its code.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
(( $# )) || { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
nodes=$(lrc_excluded_nodes) || exit 2
extra=()
[[ -n $nodes ]] && extra=(--exclude="$nodes")
part="" account="" prev=""
for a in "$@"; do
    if [[ $prev =~ ^-[ApJoetNncwxdDaqCGLMi]$ || $prev =~ ^--(partition|account)$ ]]; then
        [[ $prev == -p || $prev == --partition ]] && part=$a
        [[ $prev == -A || $prev == --account ]] && account=1
        prev=""
        continue
    fi
    case $a in
        --partition=*) part=${a#*=} ;;
        -p?*) part=${a#-p} ;;
        --account=*|-A?*) account=1 ;;
        -*) ;;
        *) break ;;
    esac
    prev=$a
done
if [[ -n $part && -z $account && $part != *,* ]]; then
    read -r _ acct _ qos _ < <(lrc_partition "$part") || exit 2
    extra+=(--account="$acct" --qos="$qos")
fi
exec sbatch ${extra[@]+"${extra[@]}"} "$@"
