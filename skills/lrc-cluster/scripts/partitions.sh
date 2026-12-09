#!/bin/bash
# Partitions you can submit to, from your SLURM associations and sinfo: "PARTITION ACCOUNT CORES_PER_NODE" for each
# uncharged one, or for PARTITION. The account prefers LRC_DEFAULT_ACCOUNT (etc/site.conf); cores are the smallest
# node of the partition. Scripts take accounts and core counts from here, never hard-coded.
# usage: lrc-partitions [-a] [-l] [PARTITION]
#   -a  include charged partitions (LRC_CHARGED_ACCOUNTS); they need the user's approval before any submission
#   -l  add the QOS and CHARGED (yes|no) columns
# Exits 2 for a partition you cannot use, or a charged one without -a.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
all="" long=""
while getopts "al" opt; do
    case $opt in a) all=1 ;; l) long=1 ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1))
table=$(lrc_partitions) || exit 1
if [[ -n ${1:-} ]]; then
    table=$(awk -v p="$1" '$1 == p' <<< "$table")
    [[ -n $table ]] || lrc_die "no partition $1 for $USER (see lrc-partitions -a)"
    [[ -n $all || $(awk '{print $5}' <<< "$table") == no ]] || lrc_die "$1 is charged; ask the user, then use -a"
elif [[ -z $all ]]; then
    table=$(awk '$5 == "no"' <<< "$table")
fi
if [[ -n $long ]]; then echo "$table"; else awk '{print $1, $2, $3}' <<< "$table"; fi
