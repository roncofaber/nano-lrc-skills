#!/bin/bash
# Prints the excluded nodes as one comma-separated list (empty if none), for sbatch --exclude and the node scripts.
# usage: lrc-excluded-nodes [-v]
# The list joins the group list LRC_EXCLUDE_NODES_FILE (etc/site.conf; $EXCLUDE_NODES_FILE replaces it if set, empty
# for none) and your personal list LRC_PERSONAL_EXCLUDE_FILE. -v prints "NODE LAYER" lines (shared, override or
# personal) instead. Entries and their recheck dates: lrc-exclude list.
# Exits 2 if EXCLUDE_NODES_FILE names a file that cannot be read.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
if [[ ${1:-} == -v ]]; then
    if [[ -n ${EXCLUDE_NODES_FILE+set} ]]; then layer=override file=$EXCLUDE_NODES_FILE; else layer=shared file=${LRC_EXCLUDE_NODES_FILE:-}; fi
    { lrc_list_nodes "$file" | sed "s/\$/ $layer/"; lrc_list_nodes "${LRC_PERSONAL_EXCLUDE_FILE:-}" | sed 's/$/ personal/'; } | awk '!seen[$1]++'
    exit 0
fi
lrc_excluded_nodes || lrc_die "cannot read EXCLUDE_NODES_FILE=$EXCLUDE_NODES_FILE"
