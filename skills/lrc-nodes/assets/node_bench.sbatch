#!/bin/bash
#SBATCH --job-name=nodebench
#SBATCH --exclusive
#SBATCH --nodes=1
#SBATCH --cpus-per-task=1
#SBATCH --time=00:10:00
#SBATCH --output=nodebench-%N-%j.out

# One-minute compute benchmark of one node: a node can pass SLURM, scratch and SMT checks and still run MD much slower.
# Submit with lrc-node-bench submit PARTITION SUSPECT GOOD, or by hand, one job per node (A/B):
#   sbatch -p PART -A ACCOUNT --export=ALL,MODULE=MOD -w SUSPECT node_bench.sbatch
#   sbatch -p PART -A ACCOUNT --export=ALL,MODULE=MOD -w GOOD node_bench.sbatch
# Prints "NODEBENCH node partition ranks timesteps/s" ("failed" for the rate when mpirun fails). A node more than LRC_BENCH_DEGRADED_PCT (default 25) percent below the good node is degraded.
# Reference rates (2026-10): etna 24 ranks ~10000 timesteps/s, etna_bigmem 32 ranks ~12700.

set -euo pipefail
module load "${MODULE:?set MODULE, e.g. via lrc-node-bench}"
work=$(mktemp -d "${SLURM_SUBMIT_DIR:-$PWD}/nodebench.XXXXXX")
cd "$work"
cat > in.lj <<'EOF'
units lj
atom_style atomic
lattice sc 0.8
region box block 0 12 0 12 0 12
create_box 1 box
create_atoms 1 box
mass 1 1.0
velocity all create 1.4 72838
pair_style lj/cut 2.5
pair_coeff 1 1 1.0 1.0 2.5
neighbor 0.3 bin
timestep 0.005
fix 1 all nve
run 50000
EOF
ranks=$(( SLURM_CPUS_ON_NODE * SLURM_NNODES ))
export OMP_NUM_THREADS=1
rate=failed
if mpirun --bind-to core --map-by core -np "$ranks" "$LMP_EXEC" -in in.lj -log bench.log -screen none; then
    rate=$(awk '/^Performance:/ {for (i = 1; i <= NF; i++) if ($i == "timesteps/s,") print $(i - 1)}' bench.log)
fi
if (( SLURM_NNODES > 1 )); then
    echo "NODEPAIR $(scontrol show hostnames "$SLURM_JOB_NODELIST" | paste -sd,) $SLURM_JOB_PARTITION $ranks $rate"
else
    echo "NODEBENCH $(hostname) $SLURM_JOB_PARTITION $ranks $rate"
fi
cd .. && rm -r "$work"
