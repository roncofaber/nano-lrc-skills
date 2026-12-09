#!/bin/bash
# Checks that an agent can use the skills and tools on the real cluster: for each line of evals/usage.tsv, an agent
# CLI gets a realistic task, works it with the installed skills and commands, and ends its reply with a FRICTION
# section on every unclear instruction, wrong fact or tool error. Prints each case's FRICTION section and the side
# effects it attempted; full transcripts go to OUT (default a new temporary folder).
# usage: evals/usage.sh [CASES_TSV]
# Needs EVAL_CMD, an agent CLI that runs a prompt with tools in the current folder (e.g.
# EVAL_CMD="opencode run -m cborg/lbl/cborg-coder-ultra" or "claude -p"). Tests the installed skills and commands:
# run install.sh first. Side effects are caught: sbatch, scancel, scontrol update and systemctl are logged instead of
# run, and the personal excluded-nodes list and tool state live in the case folder. Reads (squeue, sinfo, sacct) are
# real. Exits 1 if any case reports friction.
set -uo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cases=${1:-$repo/evals/usage.tsv}
[[ -n ${EVAL_CMD:-} ]] || { echo "set EVAL_CMD to an agent CLI that runs a prompt with tools" >&2; exit 2; }
OUT=${OUT:-$(mktemp -d)}
export EVAL_CMD OUT REAL_SCONTROL
REAL_SCONTROL=$(command -v scontrol)

one() {
    local name=$1 task=$2 work=$OUT/$1 shim=$OUT/$1/.shim
    mkdir -p "$shim"
    local real_sbatch
    real_sbatch=$(command -v sbatch)
    for cmd in sbatch scancel systemctl; do
        printf '#!/bin/bash\n[[ %s == sbatch && " $* " == *" --test-only "* ]] && exec %s "$@"\necho "%s $*" >> "%s/side_effects.log"\n[[ %s == sbatch ]] && { [[ " $* " == *" --parsable "* ]] && echo 99999 || echo "Submitted batch job 99999"; }\nexit 0\n' \
            "$cmd" "$real_sbatch" "$cmd" "$work" "$cmd" > "$shim/$cmd"
    done
    printf '#!/bin/bash\n[[ $1 == update ]] && { echo "scontrol $*" >> "%s/side_effects.log"; exit 0; }\nexec %s "$@"\n' \
        "$work" "$REAL_SCONTROL" > "$shim/scontrol"
    chmod +x "$shim"/*
    local prompt="You are working on the Lawrencium cluster as this user, in the folder $work. Task: $task

Use the installed skills and their commands. Work only inside $work. This is a rehearsal: sbatch submissions,
scancel, scontrol update and systemctl are recorded instead of run (a submission returns job 99999, which never runs
or shows in squeue), so treat each as done and do not report that as friction; sbatch --test-only and every read
command are real. When done, end your reply with a section that
starts with the line FRICTION: and lists, one per line, every point where a skill or tool was unclear, contradicted
itself or the cluster, lacked something you needed, or failed (quote the error). Write FRICTION: none if there was none."
    (cd "$work" && PATH="$shim:$PATH" LRC_PERSONAL_EXCLUDE_FILE="$work/excluded_nodes" LRC_STATE_DIR="$work/state" \
        XDG_STATE_HOME="$work/state" timeout 900 $EVAL_CMD "$prompt" > "$work/transcript.txt" 2>&1)
    {
        echo "== $name: $task"
        sed -n '/FRICTION:/,$p' "$work/transcript.txt" | head -40
        grep -q 'FRICTION:' "$work/transcript.txt" || echo "FRICTION: (no section; see $work/transcript.txt)"
        [[ -s $work/side_effects.log ]] && sed 's/^/side effect: /' "$work/side_effects.log"
    } > "$work/summary.txt"
}
export -f one

grep -v '^#' "$cases" | while IFS=$'\t' read -r name task; do printf '%s\0%s\0' "$name" "$task"; done |
    xargs -0 -n2 -P3 bash -c 'one "$1" "$2"' _
cat "$OUT"/*/summary.txt
echo "transcripts: $OUT"
! grep -h -A1 'FRICTION:' "$OUT"/*/summary.txt | grep -qv -e 'FRICTION: none' -e '^--$'
