#!/bin/bash
#SBATCH --job-name=suite
#SBATCH --exclusive
#SBATCH --nodes=12
#SBATCH --ntasks-per-node=24  # comodino-submit-suite sets the partition's core count
#SBATCH --cpus-per-task=1
#SBATCH --time=60:00:00
#SBATCH --output=slurm-%x-%j.out

# One or more stages (wall_ramp, wall_relax, metadynamics; STAGE may be a comma-separated list run in order) of a
# shared-walker suite: all walkers start together in one mpirun split by LAMMPS -partition, one walker per node on all
# its cores, then every walker is reviewed; a stage that does not pass ends the job. Submit with
# comodino-submit-suite SUITE STAGE [PARTITION] from CAMPAIGN/99_jobs; it sets partition, account, nodes, cores per
# node, ENV_BIN and MODULE.

set -euo pipefail
SUITE=${SUITE:?} STAGE=${STAGE:?} CODE=${CODE:?pin the campaign comodino worktree}
MODULE=${MODULE:?LAMMPS module, e.g. lammps/20250722u6-gcc}

export PATH="${ENV_BIN:?the env bin/ with comodino and mdinterface}:$PATH"
export PYTHONPATH="$CODE${PYTHONPATH:+:$PYTHONPATH}"
module load "$MODULE"
LMP=$(readlink -f "$LMP_EXEC")
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

RECORDS="$(dirname "$SUITE")/records/$(basename "$SUITE")"
launcher="$RECORDS/launcher.$SLURM_JOB_ID.json"
printf '["mpirun", "--map-by", "ppr:%s:node", "--bind-to", "core", "-np", "%s", "{engine}"]\n' \
    "$SLURM_NTASKS_PER_NODE" "$SLURM_NTASKS" > "$launcher"

echo "comodino $(git -C "$CODE" rev-parse --short HEAD)  engine $MODULE $LMP $(sha256sum "$LMP" | cut -d' ' -f1)"
echo "suite $SUITE stages $STAGE  nodes $SLURM_JOB_NODELIST"
for stage in ${STAGE//,/ }; do
    echo "$(date +%FT%T) stage $stage"
    python -m comodino.md.sampling.metadynamics run --bundle "$SUITE" --stage "$stage" --reviews "$RECORDS" \
        --authorizations "$RECORDS/authorizations" --engine "$LMP" --launcher "$launcher"
done
