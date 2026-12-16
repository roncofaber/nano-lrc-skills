---
name: lrc-nodes
description: Use when a Lawrencium (LRC) job is pending (Resources, Priority) or needs several free nodes at once, when choosing which etna partition can start a job now, when sinfo shows idle*, drain or down nodes, when a node fails jobs or runs slower than its peers while SLURM reports it healthy, or when keeping an excluded-nodes list. General sbatch rules are in `lrc-cluster`.
license: MIT
compatibility: Requires a Lawrencium (LBL LRC) account in the nano group; SLURM, Lmod and bash.
---

# Free, slow and excluded nodes on Lawrencium

Commands on PATH (`lrc-cluster`, "Commands"); `-h` prints the usage. They skip the excluded nodes (below).

| Command | Script | Does |
|---|---|---|
| `lrc-free-nodes [-t] [PARTS]` | `free_nodes.sh` | usable idle nodes, other states, pending jobs and free GPUs per partition; `-t` as a table for people |
| `lrc-node-window -n N -p PARTS ...` | `node_window.sh` | waits for N usable idle nodes of one partition, then runs queued submissions |
| `lrc-node-bench submit\|pairs\|report` | `node_bench.sh` | A/B compute benchmark of suspect nodes (a list, a hostlist or `job:ID`) against one good node; `pairs` tests every node pair for a bad link |
| `lrc-job-nodes JOBID` | `job_nodes.sh` | load, swap and CPU clock of each node of a running job, suspects flagged |
| `lrc-pend-check JOBID` | `pend_check.sh` | where a pending job could start; `--move` moves it |
| `lrc-exclude add\|remove\|list\|recheck\|apply` | `exclude.sh` | the excluded-nodes registry: entries with reason, evidence and recheck date; `add` also updates your pending jobs |

## Where a job can start now

Run `lrc-free-nodes`. Only `idle=` nodes can start a job now (`sinfo -t idle` also lists `idle*` and drained nodes); `sinfo -R -p PARTITION` gives the reasons for unavailable ones. For a pending job, `lrc-pend-check JOBID` shows the move.

etna is often full, with many nodes drained. With no idle nodes, submit to `etna_bigmem` or `etna_c40` instead of queueing on `Priority`.

## Waiting for N free nodes

For a job that needs N nodes of one partition, start the watcher detached instead of polling:

```bash
setsid nohup lrc-node-window -n N -p etna,etna_bigmem,etna_c40 -q QUEUE -l LOG > /dev/null 2>&1 &
```

`QUEUE` holds one shell command per line; write it before starting the watcher, which exits when the queue is empty. When N usable nodes are idle, it runs the first line with `WINDOW_PARTITION` and `WINDOW_NODES` set, removes it and logs its output and exit code. Append lines while it runs; one watcher serves every waiting job. Its PID is in `LOG.pid` while it runs: stop it with `kill "$(cat LOG.pid)"`, never `pkill -f`, whose pattern also matches your own shell. Let the watcher submit, not the agent: an agent session can die before the window opens (`lrc-mdwatch`). A second watcher on the same log is refused, on any login node. Watchers with `-l` are registered on NFS, so `lrc-resume` restarts one that a login-node reboot killed (`lrc-mdwatch`).

A job cannot wait on several partitions instead: `sbatch -p etna,etna_c40` is refused ("Multiple partition job request not supported"), and `--dependency=singleton` copies on two partitions do not race, because singleton also waits on pending same-name jobs.

## Slow or failing nodes

- When a running job is slow (mdwatch `SLOW`), `lrc-job-nodes JOBID` flags nodes that swap, run slow clocks or have InfiniBand faults; if none, run `lrc-node-bench pairs PART job:JOBID`.
- A node can pass SLURM checks and still run MD 1.5-2x slower. Benchmark it against a known-good node of the same partition with `lrc-node-bench submit PARTITION SUSPECTS GOOD`, then `lrc-node-bench report`: exclude a `DEGRADED` node; `--clear` clears passing mdwatch suspects.
- Users cannot ssh to compute nodes (use `srun --jobid=J --overlap`). `scontrol show node n0047.etna0` shows `ThreadsPerCore=1` when SMT is off.
## Excluded nodes

- Two lists apply together: the nano group list (`LRC_EXCLUDE_NODES_FILE`, `/global/home/groups/nano/share/excluded_nodes`) and your personal list (`~/.config/nano-lrc-skills/excluded_nodes`). Every command here, `lrc-xbatch` and the CoMoDInO submitters skip both. `lrc-excluded-nodes -v` shows each node's layer.
- Exclude a node only after it failed a job while SLURM reported it healthy, or `lrc-node-bench` or `lrc-job-nodes` flagged it: `lrc-exclude add -m "WHY" -e "EVIDENCE" NODE` puts it in your list and in the exclusion of your pending jobs, so queued chain segments avoid it.
- The group list changes every member's jobs: propose a node to the user, and add it (`add -s`) or remove it (`remove -s`) only with `LRC_EDIT_SHARED=1` after they agreed.
- Entries are due for a recheck after 30 days. `lrc-exclude list -d` shows due entries; `lrc-exclude recheck -x` benches them against an idle healthy node; the housekeeping timer (every 4 hours) (`lrc-exclude timer on`) does both and removes personal entries that test healthy. Format, history and opt-ins: [references/exclusions.md](references/exclusions.md).
