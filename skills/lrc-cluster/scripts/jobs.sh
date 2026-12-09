#!/bin/bash
# Your queued and running jobs whose working directory is DIR or below it (default: the current directory), so a
# project's jobs can be found from its folder.
# usage: lrc-jobs [DIR]
# Output, one line per job: JOBID STATE PARTITION ELAPSED NODES_OR_REASON RELATIVE_WORKDIR ("." for DIR itself).
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
(( $# <= 1 )) || { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2; }
base=$(readlink -f "${1:-.}")
[[ -d $base ]] || { echo "lrc-jobs: not a directory: ${1:-.}" >&2; exit 2; }
squeue --me -h -o '%i|%T|%P|%M|%R|%Z' | awk -F'|' -v base="$base" '
    $6 == base || index($6, base "/") == 1 {
        rel = ($6 == base) ? "." : substr($6, length(base) + 2)
        r = $5; gsub(/ /, "", r)
        print $1, $2, $3, $4, r, rel
    }'
