---
name: lrc-mdwatch
description: Use when `mdwatch` is on PATH on Lawrencium and a task waits for or reacts to SLURM jobs - waiting for sbatch jobs to end, reading job events, STALLED, NEAR_TIMEOUT or PENDING_TOO_LONG events, silencing the walltime warning of self-stopping segments, a FAILED, TIMEOUT, OUT_OF_MEMORY or NODE_FAIL job, `mdwatch wait` exiting 1 or 124, or keeping a watcher alive across agent sessions. General submission rules are in `lrc-cluster`.
license: MIT
compatibility: Requires a Lawrencium (LBL LRC) account in the nano group; SLURM, Lmod and bash.
---

# mdwatch on Lawrencium

[mdwatch](https://github.com/roncofaber/mdwatch) polls your jobs every minute from a user timer and writes one JSON event per state change to `~/.local/state/mdwatch/events/`: SUBMITTED, STARTED, REQUEUED, PENDING_TOO_LONG (opt-in), DEPENDENCY_NEVER_SATISFIED, NEAR_TIMEOUT (90% of walltime), STALLED (opt-in), then the terminal state (FINISHED, FAILED, TIMEOUT, CANCELLED, OUT_OF_MEMORY, NODE_FAIL, ...). Terminal events carry the workdir, output paths, `time_used`, `cpu_efficiency` and `max_rss`: use them to size `--time` and `--mem`.

Install once per user: `/global/home/groups/nano/share/mdwatch/bin/mdwatch install`, then `mdwatch status`.

## Waiting for jobs

```bash
mdwatch wait JOBID... --timeout SECONDS   # one "JOBID STATE" line per job
mdwatch events 20                         # last 20 transitions
mdwatch show JOBID 60                     # latest event, workdir, last 60 lines of stdout/stderr
```

- Run `mdwatch wait` as a background command (in Claude Code, Bash with `run_in_background`), never in the foreground: the tool timeout kills it long before an MD job ends. Set `--timeout` above the job's expected duration.
- Exit 0: every job FINISHED. 1: at least one did not; run `mdwatch show` for each and read its diagnosis log (below) before investigating. 124: timeout with jobs still running.
- Never sleep-poll `squeue` or `mdwatch events`.

## Long-lived watchers

Agent background commands can die silently, with no output and no notification. Make nothing depend on the agent noticing in time:

- Never make a submission wait on the agent. Dependent stages go in one job; a submission that waits for free nodes goes in the queue of a detached `lrc-node-window -q` (`lrc-nodes`).
- Start anything that must outlive the session with `setsid nohup ... > /dev/null 2>&1 &`.
- A background `mdwatch wait` is only a wake-up call; the record is `mdwatch events` and the watcher logs.
- At the start of every turn run `lrc-watchers [WATCHER_LOG...]` (`scripts/watchers.sh`): it lists running waits and watchers, the last job events and the log tails. Re-attach any wait that died.

## Per-job options

Set in the job comment: `sbatch --comment=mdwatch:stall=30 ...` emits STALLED when nothing under the workdir or the job's output changed for 30 minutes. If the program writes outside the submit directory, add `watch=PATH`, or the job is falsely reported STALLED. `agent=off` skips the diagnosis agent, `notify=off` silences push notifications, `off` ignores the job. Combine options with commas.

- `walltime_warn=off` (or `=PCT`) for jobs that stop themselves before the limit, such as chained segments with a LAMMPS `timer timeout`: every segment would otherwise raise a meaningless NEAR_TIMEOUT. A real overrun still ends as TIMEOUT.
- `pend_warn=DUR` (`N` or `Nh` hours, `Nm` minutes) or `pend_warn=PCT%[:MIN[:MAX]]` (percent of the time limit, clamped; e.g. `pend_warn=25%:1h:12h`) emits PENDING_TOO_LONG once when a job has been eligible but pending that long; time waiting on a dependency or `--begin` does not count. The event carries SLURM's pending `reason`. Decimals such as `1.5` are invalid and listed by `mdwatch status`; `MDWATCH_PEND_WARN` sets a default, `pend_warn=off` overrides it.
- DEPENDENCY_NEVER_SATISFIED fires for every job as soon as its pending reason becomes `DependencyNeverSatisfied` (an `afterok` target failed). SLURM keeps such jobs pending forever unless the cluster sets `kill_invalid_depend`: fix the dependency (`scontrol update JobId=... Dependency=...`) or cancel the chain.
- `rate=STEPS_PER_S` (LAMMPS) emits SLOW once when the newest LAMMPS log under the workdir runs more than 25% below that rate after a 10-minute warm-up; the event names the nodes. Set the rate from a measured run below the spread of healthy nodes (lr6 nodes differ by about 17%), then benchmark the nodes (`lrc-node-bench submit PART job:JOBID GOOD`, `lrc-nodes`) before excluding any. `lammps` (implied by `rate=`) adds the load imbalance of the timing breakdown to the terminal event: `pair_varavg` or `kspace_varavg` above about 200, or `max_over_avg` above 2, points at a slow node.
- `probe=NAME` switches `rate=` and the terminal figures from LAMMPS to another program's probe, an executable in `~/.config/mdwatch/probes.d/` or mdwatch `probes/` (interface in the mdwatch README, Probes). For a new program, write a probe instead of parsing its logs in the agent.

## Failure diagnosis (optional)

Copy `/global/home/groups/nano/share/mdwatch/examples/opencode-agent.sh` to `~/.config/mdwatch/hooks.d/20-opencode-agent.sh` and set `MDWATCH_AGENT_MODEL` in `~/.config/mdwatch/config.env`; it needs [opencode](https://opencode.ai) with a configured provider. On FAILED, TIMEOUT, OUT_OF_MEMORY, NODE_FAIL, BOOT_FAIL and STALLED it runs a read-only diagnosis (no edits, submissions or cancels; one per batch failing for the same cause) and writes `~/.local/state/mdwatch/agent_logs/<time>_<jobid>_<state>.log`.
