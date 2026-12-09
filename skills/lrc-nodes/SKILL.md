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
| `lrc-node-bench submit\|report` | `node_bench.sh` | A/B compute benchmark of a suspect node against a good one |
| `lrc-exclude [-m WHY] NODE...` | `exclude.sh` | adds nodes to your personal excluded list and to the exclusion of your pending jobs; `-r` removes, `-l` lists |

## Where a job can start now

Run `lrc-free-nodes` (default: every uncharged partition you can use). Only `idle=` nodes can start a job now (`sinfo -t idle` also lists unusable `idle*` nodes); `sinfo -R -p PARTITION` gives the reasons for the unavailable ones.

etna is often full, with many nodes drained. When it has no idle nodes, submit to `etna_bigmem` or `etna_c40` instead of queueing on `Priority`, and note the partition, since throughput differs.

## Waiting for N free nodes

For a job that needs N nodes of one partition, start the watcher detached instead of polling:

```bash
setsid nohup lrc-node-window -n N -p etna,etna_bigmem,etna_c40 -q QUEUE -l LOG > /dev/null 2>&1 &
```

`QUEUE` holds one shell command per line; write it before starting the watcher, which exits when the queue is empty. Each time N usable nodes are idle, it runs the first line with `WINDOW_PARTITION` and `WINDOW_NODES` set, removes it and logs its output and exit code. Append lines while it runs; one watcher serves every waiting job in order. Its PID is in `LOG.pid` while it runs: stop it with `kill "$(cat LOG.pid)"`, never `pkill -f`, whose pattern also matches your own shell. A second watcher on the same log is refused.

Let the watcher submit, not the agent: an agent session can die before the window opens (`lrc-mdwatch`).

## Slow or failing nodes

- A node can pass SLURM, scratch and SMT checks and still run MD 1.5-2x slower. Benchmark it against a known-good node of the same partition with `lrc-node-bench submit PARTITION SUSPECT GOOD` (about a minute each), then `lrc-node-bench report`: a node marked `DEGRADED` (more than 25% below the best) goes in your excluded-nodes list.
- Users cannot ssh to compute nodes. `scontrol show node n0047.etna0` (full hostname) shows `ThreadsPerCore=1` when SMT is off.
## Excluded nodes

- The nano group shares one list, `/global/home/groups/nano/share/excluded_nodes` (`LRC_EXCLUDE_NODES_FILE` in `etc/site.conf`): one node per line with a `#` comment saying who, when and why. Every command here, `lrc-xbatch` and the CoMoDInO submit commands skip those nodes.
- Add a node only after it failed a job while SLURM reported it healthy, or after `lrc-node-bench` marked it `DEGRADED`, and ask the user first: the list changes every member's jobs. Remove it once a benchmark pair shows it healthy again.
- Your personal list (`LRC_PERSONAL_EXCLUDE_FILE`, default `~/.config/nano-lrc-skills/excluded_nodes`) is added to the group list by every tool. A node you confirmed slow (`DEGRADED`, or a SLOW event you checked) goes there at once with `lrc-exclude -m "WHY" NODE`, which also updates your pending jobs, so queued chain segments avoid it. Adding it to the group list still needs the user.
- `EXCLUDE_NODES_FILE=FILE` replaces the group list; `EXCLUDE_NODES_FILE=` drops it. `lrc-excluded-nodes` prints the list in effect.
