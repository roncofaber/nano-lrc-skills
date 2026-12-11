---
name: lrc-mdwatch
description: Use when `mdwatch` is on PATH on Lawrencium and a task waits for or reacts to SLURM jobs - waiting for sbatch jobs to end, reading job events, STALLED, NEAR_TIMEOUT or PENDING_TOO_LONG events, silencing the walltime warning of self-stopping segments, a FAILED, TIMEOUT, OUT_OF_MEMORY or NODE_FAIL job, `mdwatch wait` exiting 1 or 124, or keeping a watcher alive across agent sessions. General submission rules are in `lrc-cluster`.
license: MIT
compatibility: Requires a Lawrencium (LBL LRC) account in the nano group; SLURM, Lmod and bash.
---

# mdwatch on Lawrencium

[mdwatch](https://github.com/roncofaber/mdwatch) polls your jobs every minute from a user timer and writes one JSON event per state change to `~/.local/state/mdwatch/events/`: SUBMITTED, STARTED, REQUEUED, PENDING_TOO_LONG (opt-in), DEPENDENCY_NEVER_SATISFIED, NEAR_TIMEOUT (90% of walltime), STALLED, SLOW and SHORT_OF_TARGET (opt-in), then the terminal state (FINISHED, FAILED, TIMEOUT, CANCELLED, OUT_OF_MEMORY, NODE_FAIL, ...). Terminal events carry the workdir, output paths, `time_used`, `cpu_efficiency` and `max_rss`: use them to size `--time` and `--mem`.

Install once per user: `/global/home/groups/nano/share/mdwatch/bin/mdwatch install`, then `mdwatch status`.

## Waiting for jobs

```bash
mdwatch wait JOBID... --timeout SECONDS   # one "JOBID STATE" line per job
mdwatch wait --dir PROJECT --fail-fast --on SLOW,STALLED,PENDING_TOO_LONG --timeout SECONDS
mdwatch events 20                         # last 20 transitions
mdwatch show JOBID 60                     # latest event, workdir, last 60 lines of stdout/stderr
```

- Run `mdwatch wait` as a background command (in Claude Code, Bash with `run_in_background`): a foreground tool timeout kills it. Set `--timeout` above the job's expected duration.
- Exit 0: every job FINISHED. 1: at least one did not; run `mdwatch show` for each and read its diagnosis log (below) first. 3: a job raised an `--on` event; act on it now (SLOW: `lrc-job-nodes JOBID`; `MDWATCH_SLOW_CHECK="lrc-job-nodes -s"` names suspects in the event). 124: timeout with jobs still running.
- `--dir` watches every job under the folder, including later submissions, so the same command re-arms the wait.
- Never sleep-poll `squeue` or `mdwatch events`.

## Long-lived watchers

Agent background commands can die silently, with no output and no notification. Make nothing depend on the agent noticing in time:

- Never make a submission wait on the agent. Dependent stages go in one job; a submission that waits for free nodes goes in the queue of a detached `lrc-node-window -q` (`lrc-nodes`).
- Start what must outlive the session with `setsid nohup ... > /dev/null 2>&1 &`.
- A background `mdwatch wait` is only a wake-up call; the record is `mdwatch events` and the watcher logs.
- At the start of every turn run `lrc-watchers [WATCHER_LOG...]` (`scripts/watchers.sh`): it lists running waits and watchers, the last job events and the log tails. Re-attach any wait that died. If the session opened with a "Lawrencium state at session start" note, that was `lrc-watchers --session` from a hook: act on it.

## Login-node reboots

A login-node reboot or crash kills the timers (mdwatch, `lrc-exclude-housekeep`), every `lrc-node-window` watcher and agent waits; the root is tmpfs, so it also loses linger. After one, or when the session note reports login node problems, run `lrc-resume` (`scripts/resume.sh`) on the login node you are on: it turns linger back on, starts enabled timers that are not running and restarts registered watchers (`lrc-watchers --restore`) with their remaining queue and timeout. A watcher still alive on another login node is left alone; one stopped with `kill` is not restored. `lrc-resume --check` changes nothing. Then re-attach your `mdwatch wait`s. With mdwatch's timer on two login nodes, the surviving one pushes HOST_DOWN when the other stops.

## Per-job options

Set in the job comment: `sbatch --comment=mdwatch:stall=30 ...` emits STALLED when nothing under the workdir or the job's output changed for 30 minutes. If the program writes outside the submit directory, add `watch=PATH`, or the job is falsely reported STALLED. `agent=off` skips the diagnosis agent, `notify=off` silences push notifications, `off` ignores the job. Combine options with commas.

- `walltime_warn=off` on jobs that stop themselves before the limit (chained segments with a LAMMPS `timer timeout`).
- `pend_warn=DUR|PCT%[:MIN[:MAX]]` (e.g. `25%:1h:12h`) emits PENDING_TOO_LONG on charged or multi-node jobs that may never start. DEPENDENCY_NEVER_SATISFIED fires for any job whose `afterok` target failed: SLURM keeps it pending forever.
- `rate=STEPS_PER_S` emits SLOW below an expected rate; `target` emits SHORT_OF_TARGET when the measured rate projects a run that must finish in this job to stop before its target step, with no baseline needed. `probe=NAME` reads another program than LAMMPS: write a probe instead of parsing its logs in the agent.

Forms, thresholds, node checks and the probe interface: [references/job-options.md](references/job-options.md).

## Failure diagnosis (optional)

Copy `/global/home/groups/nano/share/mdwatch/examples/opencode-agent.sh` to `~/.config/mdwatch/hooks.d/20-opencode-agent.sh` and set `MDWATCH_AGENT_MODEL` in `~/.config/mdwatch/config.env`; it needs [opencode](https://opencode.ai) with a configured provider. On FAILED, TIMEOUT, OUT_OF_MEMORY, NODE_FAIL, BOOT_FAIL and STALLED it runs a read-only diagnosis (no edits, submissions or cancels; one per batch failing for the same cause) and writes `~/.local/state/mdwatch/agent_logs/<time>_<jobid>_<state>.log`.
