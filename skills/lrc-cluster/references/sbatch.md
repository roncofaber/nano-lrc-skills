# sbatch gotchas on Lawrencium

- SLURM spools the batch script: a `BASH_SOURCE[0]`-based `cd` lands in the spool directory. Use `cd "${SLURM_SUBMIT_DIR:-$(pwd)}"`.
- Editing a batch script does not change jobs already queued: they run the copy stored at submission. `lrc-resubmit -n JOBS` shows, and `lrc-resubmit JOBS` does, a resubmission with the current script that keeps each job's options, hold and dependencies and repoints jobs that depend on them; `-r FILE` appends the new ids to FILE in each job's directory (a chain's job list).
- `/tmp` is node-local: `--output=/tmp/...` never reaches the login node.
- OpenMPI takes its slots from the allocation: `--ntasks=1 --cpus-per-task=24` makes `mpirun -np 4` fail with "not enough slots". Keep `--cpus-per-task=1` with `--exclusive` or `--ntasks=N`.
- `--export=VAR=x` replaces the whole environment (PATH, HOME and SLURM variables are lost; multi-node launches fail). Use `--export=ALL,VAR=x` with absolute paths.
- Module state does not carry into the job's shell: load modules in the script that uses them.
- Never rename a directory a running job uses: the next `mpirun` re-resolves the cwd by path and dies with "Open RTE was unable to initialize properly ... attempting to get the cwd. Returned value -11".
