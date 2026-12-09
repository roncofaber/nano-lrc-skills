#!/bin/bash
# Prints the excluded nodes as one comma-separated list (empty if none), for sbatch --exclude and the node scripts.
# usage: lrc-excluded-nodes
# The list is $EXCLUDE_NODES_FILE if set (set it empty to exclude nothing), else LRC_EXCLUDE_NODES_FILE (etc/site.conf:
# the group list). Nodes are comma-, space- or newline-separated; "#" starts a comment.
# Exits 2 if EXCLUDE_NODES_FILE names a file that cannot be read.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
lrc_excluded_nodes || lrc_die "cannot read EXCLUDE_NODES_FILE=$EXCLUDE_NODES_FILE"
