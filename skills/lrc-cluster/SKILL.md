---
name: lrc-cluster
description: Use when working on the LBL Lawrencium cluster (LRC, SLURM) as a nano group member - writing or submitting sbatch scripts, choosing a partition or account, finding which jobs belong to a project folder, binding MPI ranks, loading Lmod modules from the nano group tree, building software, or planning GPU runs - or when a job fails with "not enough slots", "Open RTE was unable to initialize properly ... get the cwd", a lost environment after `sbatch --export`, MPI ranks running far slower than expected, or SSH to lrc-login failing ("Too many authentication failures", OTP prompts, an expired SSH certificate). For free, slow or excluded nodes use `lrc-nodes`; for LAMMPS `lrc-lammps`; for job events and failure diagnosis `lrc-mdwatch`.
license: MIT
compatibility: Requires a Lawrencium (LBL LRC) account in the nano group; SLURM, Lmod and bash.
---

# Lawrencium (LRC) for nano members

SLURM 25.05, Rocky 8, Lmod. Follow these conventions unless the user says otherwise. Node counts and health change: check them (`lrc-nodes`) before planning around them.

## Commands

The tools are commands on PATH, linked into `~/.local/bin` by the skills' `install.sh` (each is a script in its skill's `scripts/`); `-h` prints the usage. If `lrc-partitions` is not found, ask the user to rerun `install.sh`.

| Command | Script | Does |
|---|---|---|
| `lrc-partitions [-a] [-l] [PART]` | `partitions.sh` | your partitions with account and cores per node, from your SLURM associations |
| `lrc-xbatch [sbatch options] SCRIPT` | `xbatch.sh` | `sbatch` that skips the excluded nodes and fills in the account and QOS of `-p PART` |
| `lrc-excluded-nodes` | `excluded_nodes.sh` | the excluded nodes as one comma-separated list (`lrc-nodes`) |
| `lrc-jobs [DIR]` | `jobs.sh` | your queued and running jobs whose working directory is under DIR |

Site defaults (excluded-nodes list, preferred account, default partition, LAMMPS module) live in the repo's `etc/site.conf`; override them in `~/.config/nano-lrc-skills/config` or the environment.

## Partitions and accounts

| Partition | Account | Cores/node | Notes |
|---|---|---|---|
| `etna` | `nano` | 24 | free, preferred for CPU MD; 64 GB |
| `etna_bigmem` | `nano` | 32 | free; 95 GB |
| `etna_c40` | `nano` | 40 | free; 96 GB |
| `dirac1` | `dirac1` | 24 | free; the `nano` account is rejected here |
| `etna_gpu` | `nano` | 8 | free; 2x V100 16 GB (sm_70), `--gres=gpu:V100:N`, N <= 2 |
| `es0`, `es1`, `es2` | `ac_nanotheory` | | paid GPUs ([references/software.md](references/software.md)) |
| anything else (`lr*`, `cf1`, `cm*`, ...) | | | paid or unverified |

- Submitting to a paid or unverified partition needs explicit user confirmation first. `lrc-partitions -a -l` marks charged ones; the tools refuse them unless `LRC_ALLOW_CHARGED=1`, which you set only after the user agreed.
- QOS is `normal` on every free partition. Scripts take accounts, QOS and core counts from `lrc-partitions`, never hard-coded.

## Submitting

- Start from [assets/mpi_cpu.sbatch](assets/mpi_cpu.sbatch) and pick the partition at submission (`lrc-xbatch -p etna_c40 ...`). It takes whole nodes and runs one bound rank per allocated core, `$(( SLURM_CPUS_ON_NODE * SLURM_NNODES ))`: never hard-code 24. Use fewer ranks only for a measured reason, and record it.
- Size `--time` from measured throughput.
- Submit with `lrc-xbatch` (`lrc-nodes` for the excluded-nodes list). Find a project's jobs with `lrc-jobs DIR`. Never hold `salloc` sessions for real work: they block the session and die with it.
- One job per configuration: independent rank counts or parameter points are separate jobs or a job array (`sbatch --array`), never a loop or a set of programs inside one allocation. Dependent steps of one calculation go in one job (a chain script).
- Never sleep-poll `squeue`. Use `mdwatch` if it is on PATH (`lrc-mdwatch`), otherwise check back later.
- Long-lived project data goes on `/global/scratch/users/$USER/`, not `$HOME`.
- Record findings in the project's `AGENTS.md`.
- At most 100 jobs pending plus running; never traverse shared filesystems unbounded; find software with `module spider` ([references/agents.md](references/agents.md)).

## MPI binding is mandatory

Unbound ranks run up to 14x slower on etna.

- OpenMPI: `mpirun --bind-to core --map-by core -np N EXE`; across nodes `--map-by ppr:CORES:node --bind-to core`.
- Intel MPI: `I_MPI_PIN=1 I_MPI_PIN_DOMAIN=core`; check the pin map once with `I_MPI_DEBUG=4`.
- `export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1` unless the code is deliberately hybrid.
- Never launch MPI ranks with `srun` on etna: it does not bind (`--cpu-bind=cores` is ignored), OpenMPI then pins every rank to core 0 and runs about 1000x slower. Coupled replicas (e.g. shared-bias metadynamics walkers) use one `mpirun` with LAMMPS `-partition` (`comodino-metadynamics`).

## sbatch gotchas

Read [references/sbatch.md](references/sbatch.md) before writing a job script: spooled scripts and `cd`, node-local `/tmp`, "not enough slots", `--export`, module state, renamed job directories.

## Environment

- `crontab` and `scrontab` may be disabled: run recurring tasks as systemd user timers (`systemctl --user list-timers`), which survive logout only with linger (`loginctl show-user $USER -p Linger`).
- Group modules, Python environments, building software, GPU architectures and Jupyter: [references/software.md](references/software.md).
- Logging in from a workstation (MFA, "Too many authentication failures", SSH certificates, VS Code Remote-SSH, Open OnDemand, Globus): [references/access.md](references/access.md).
