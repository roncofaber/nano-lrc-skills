#!/bin/bash
#SBATCH --job-name=NAME
#SBATCH --account=ACCOUNT
#SBATCH --partition=PARTITION
#SBATCH --qos=QOS
#SBATCH --exclusive
#SBATCH --nodes=1
#SBATCH --cpus-per-task=1
#SBATCH --time=12:00:00
#SBATCH --output=slurm-%j.out

set -euo pipefail
cd "${SLURM_SUBMIT_DIR:-$(pwd)}"

module load MODULE
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1

# one rank per allocated core of the partition (lrc-partitions gives ACCOUNT, QOS and cores)
ranks=$(( SLURM_CPUS_ON_NODE * SLURM_NNODES ))
mpirun --bind-to core --map-by core -np "$ranks" EXE ARGS
