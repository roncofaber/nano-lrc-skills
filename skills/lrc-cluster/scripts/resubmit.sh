#!/bin/bash
# Replace pending jobs with fresh submissions of their batch script as it is on disk now: SLURM stores a job's
# script at submission, so an edited script reaches queued jobs only this way. Each job is resubmitted with its own
# sbatch line (sacct SubmitLine) from its working directory, its current dependency and user hold. Dependencies on
# a replaced job, among the replacements and in your other pending jobs, move to its replacement. The old jobs are
# held first and cancelled last; if any step fails, the new jobs are cancelled and the old ones restored.
# usage: lrc-resubmit [-n] [-r FILE] JOBID|FIRST-LAST...
#   -n        print what would be done, change nothing
#   -r FILE   append "NEW resubmitted_from=OLD submitted=TIME" to FILE in each job's working directory, e.g. a
#             chain's job list
# Output: one "OLD NEW" line per replaced job, then "dependent JOBID: OLD_DEP -> NEW_DEP" lines.
# The new jobs run with the caller's environment. Array jobs and submit lines with quoted spaces are refused.
set -euo pipefail
shopt -s extglob
usage() { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit "${1:-0}"; }
dry=0 record=""
while getopts "nr:h" o; do case $o in n) dry=1 ;; r) record=$OPTARG ;; h) usage ;; *) usage 2 >&2 ;; esac; done
shift $((OPTIND - 1))
(( $# )) || usage 2 >&2
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"

ids=()
for a in "$@"; do
    if [[ $a =~ ^([0-9]+)-([0-9]+)$ ]]; then
        (( BASH_REMATCH[2] >= BASH_REMATCH[1] && BASH_REMATCH[2] - BASH_REMATCH[1] < 1000 )) || lrc_die "bad range $a"
        for (( i = BASH_REMATCH[1]; i <= BASH_REMATCH[2]; i++ )); do ids+=("$i"); done
    elif [[ $a =~ ^[0-9]+$ ]]; then ids+=("$a")
    else lrc_die "not a job id: $a"
    fi
done

declare -A line wdir dep held new
deps_of() { squeue -h -j "$1" -o '%E' 2>/dev/null | sed 's/([^)]*)//g; s/^(null)$//'; }
remap() {  # DEP: replace every old id in a dependency string by its replacement
    local d=$1 o
    for o in "${!new[@]}"; do d=$(sed -E "s/:$o([^0-9]|\$)/:${new[$o]}\1/g" <<< "$d"); done
    echo "$d"
}
for j in "${ids[@]}"; do
    read -r st reason <<< "$(squeue -h -j "$j" -o '%T %r' 2>/dev/null)" || true
    [[ ${st:-} == PENDING ]] || lrc_die "job $j is ${st:-not in the queue}, not PENDING"
    [[ $(squeue -h -j "$j" -o '%K') == N/A ]] || lrc_die "job $j is an array job"
    IFS='|' read -r sl wd < <(sacct -j "$j" -X -n -P -o SubmitLine,WorkDir | head -1)
    line[$j]=$sl wdir[$j]=$wd
    [[ ${line[$j]} == sbatch\ * ]] || lrc_die "job $j: no sbatch SubmitLine in sacct"
    [[ ${line[$j]} != *[\"\']* ]] || lrc_die "job $j: SubmitLine has quotes, resubmit it by hand: ${line[$j]}"
    dep[$j]=$(deps_of "$j")
    [[ $reason == JobHeldUser ]] && held[$j]=1
done

declare -A inset; for j in "${ids[@]}"; do inset[$j]=1; done
dependents=()
while read -r j d; do
    [[ -n ${inset[$j]:-} || -z $d ]] && continue
    for o in "${ids[@]}"; do
        [[ $d =~ :$o([^0-9]|$) ]] && { dependents+=("$j"); dep[$j]=${d//\(+([a-z])\)/}; break; }
    done
done < <(squeue --me -h -t PD -o '%i %E')

# submission order: a job after every replaced job it depends on
order=() left=("${ids[@]}")
declare -A done_
while (( ${#left[@]} )); do
    rest=() progress=0
    for j in "${left[@]}"; do
        ready=1
        for o in "${ids[@]}"; do [[ -z ${done_[$o]:-} && $o != "$j" && ${dep[$j]} =~ :$o([^0-9]|$) ]] && ready=0; done
        if (( ready )); then order+=("$j"); done_[$j]=1; progress=1; else rest+=("$j"); fi
    done
    (( progress )) || lrc_die "dependency cycle among ${left[*]}"
    left=(${rest[@]+"${rest[@]}"})
done

argv() {  # JOBID: the stored sbatch arguments without dependency, hold and parsable options
    local -a w out; local skip=0 a
    read -ra w <<< "${line[$1]#sbatch }"
    for a in "${w[@]}"; do
        (( skip )) && { skip=0; continue; }
        case $a in
            -d|--dependency) skip=1 ;;
            -d?*|--dependency=*|-H|--hold|--parsable) ;;
            *) out+=("$a") ;;
        esac
    done
    printf '%s\n' "${out[@]}"
}

if (( dry )); then
    for j in "${order[@]}"; do new[$j]="NEW$j"; done
    for j in "${order[@]}"; do
        mapfile -t a < <(argv "$j"); d=$(remap "${dep[$j]}")
        echo "$j: cd ${wdir[$j]} && sbatch --parsable${held[$j]:+ --hold}${d:+ --dependency=$d} ${a[*]}"
    done
    for j in ${dependents[@]+"${dependents[@]}"}; do echo "dependent $j: ${dep[$j]} -> $(remap "${dep[$j]}")"; done
    echo "then cancel ${ids[*]}"
    [[ -n $record ]] && for j in "${order[@]}"; do echo "append to ${wdir[$j]}/$record: NEW$j resubmitted_from=$j"; done
    exit 0
fi

was_held=()
for j in "${ids[@]}"; do [[ -n ${held[$j]:-} ]] && was_held+=("$j"); done
scontrol hold "${ids[@]}"
updated=()
rollback() {
    echo "lrc-resubmit: $1; rolling back" >&2
    local j n=()
    for j in "${!new[@]}"; do n+=("${new[$j]}"); done
    (( ${#n[@]} )) && scancel "${n[@]}" || true
    for j in ${updated[@]+"${updated[@]}"}; do scontrol update JobId="$j" Dependency="${dep[$j]}" || echo "restore dependency of $j to ${dep[$j]} by hand" >&2; done
    for j in "${ids[@]}"; do [[ -n ${held[$j]:-} ]] || scontrol release "$j" || true; done
    exit 1
}
for j in "${ids[@]}"; do
    [[ $(squeue -h -j "$j" -o '%T') == PENDING ]] || rollback "job $j started before it was held"
done
for j in "${order[@]}"; do
    mapfile -t a < <(argv "$j"); d=$(remap "${dep[$j]}")
    res=$(cd "${wdir[$j]}" && sbatch --parsable ${held[$j]:+--hold} ${d:+--dependency="$d"} "${a[@]}") || rollback "sbatch failed for $j"
    new[$j]=${res%%;*}
done
for j in ${dependents[@]+"${dependents[@]}"}; do
    scontrol update JobId="$j" Dependency="$(remap "${dep[$j]}")" || rollback "could not update the dependency of $j"
    updated+=("$j")
done
scancel "${ids[@]}"
for j in "${order[@]}"; do
    echo "$j ${new[$j]}"
    [[ -n $record ]] && { echo "${new[$j]} resubmitted_from=$j submitted=$(date -Is)" >> "${wdir[$j]}/$record" || echo "lrc-resubmit: could not append to ${wdir[$j]}/$record" >&2; }
done
for j in ${dependents[@]+"${dependents[@]}"}; do echo "dependent $j: ${dep[$j]} -> $(remap "${dep[$j]}")"; done
