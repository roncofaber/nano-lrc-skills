# nano-lrc-skills

[Agent skills](https://agentskills.io) and scripts for running calculations on the LBL Lawrencium cluster (LRC) as a member of the nano group: SLURM partitions and accounts, MPI binding, node health, LAMMPS, job watching, and CoMoDInO molecular dynamics campaigns, plus the LBL Berkelium Kubernetes cluster for GPU and container work. They work in any agent that reads `~/.agents/skills` or `~/.claude/skills` (Codex, Gemini CLI, opencode, Claude Code, ...), and every tool is also a command on PATH that people run by hand.

The skills encode site facts (partition names, core counts, the nano module tree, measured performance), so outside Lawrencium they are mostly an example of how to write cluster skills for your own site.

## Install

On Lawrencium, use the group's shared copy. No clone needed:

```bash
/global/home/groups/nano/share/agent-skills/install.sh
```

Anywhere else, clone and install:

```bash
git clone https://github.com/roncofaber/nano-lrc-skills.git && nano-lrc-skills/install.sh
```

`install.sh` symlinks each skill into `~/.agents/skills` and `~/.claude/skills` (and `$CLAUDE_CONFIG_DIR/skills` when that is set), and each command in `bin/` into `~/.local/bin` (which must be on PATH). It never touches files that are not its own. `--check` shows what would change, `--uninstall` removes its links.

Optionally, `install.sh --personal` creates your own `$USER-lrc` skill from [a template](templates/personal-lrc/SKILL.md) for your paths, checkouts, Python env and what agents may do without asking. Fill in its TODO lines; it is never overwritten.

### Session-start summary (recommended)

Background waits die with the agent session that started them. Register `lrc-watchers --session` as a session-start hook so every new or resumed session starts with your jobs, running node-window watchers, the last day's job problems and mdwatch warnings (it prints nothing when there is nothing to report):

- Claude Code, in `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`):

  ```json
  "hooks": { "SessionStart": [ { "matcher": "startup|resume|clear|compact",
    "hooks": [ { "type": "command", "command": "lrc-watchers --session", "timeout": 60 } ] } ] }
  ```

- Codex, in `~/.codex/hooks.json`, as a `SessionStart` command hook running `lrc-watchers --session`; review and trust it with `/hooks`.
- opencode has no session-start hook: its agents rely on the `lrc-mdwatch` skill, which says to run `lrc-watchers` at the start of a turn.

### Login-node reboots

Login nodes keep linger on a tmpfs root, so a reboot stops your timers (mdwatch, `lrc-exclude-housekeep`) and kills node-window watchers until you log in again. Run `lrc-resume` after logging in, or once per boot from your shell profile; `lrc-watchers --session` reports the problem to a new agent session. Enable linger and the timers on two login nodes (run `lrc-resume` on each) so one keeps watching while the other reboots; mdwatch then pushes HOST_DOWN when one stops.

## Staying up to date

The shared copy follows `main` on GitHub and refreshes itself every few hours. Because skills are symlinks, changes to existing skills reach you automatically. When a skill is added, renamed or removed, rerun `install.sh` once.

## Changing the skills

Never edit the shared copy: it belongs to the maintainer and local edits block its updates. Instead:

1. Clone the repo into your own space (fork it first if you cannot push to it), and create a branch.
2. Make your change, following [CONTRIBUTING.md](CONTRIBUTING.md). Run `tests/run.sh` and `./check.sh`.
3. To try it in your agent before merging, point your links at your clone, then switch back when done:

   ```bash
   /global/home/groups/nano/share/agent-skills/install.sh --uninstall && ./install.sh     # use your clone
   ./install.sh --uninstall && /global/home/groups/nano/share/agent-skills/install.sh     # back to shared
   ```

4. Open a pull request. CI runs the same checks. Once merged, everyone gets it at the next refresh.

## Excluded nodes

Nodes that fail jobs or run slow while SLURM calls them healthy go in the group list, `/global/home/groups/nano/share/excluded_nodes`, or first in a personal list, `~/.config/nano-lrc-skills/excluded_nodes`. Every script that submits or picks nodes skips both, so one member's finding protects everyone. `lrc-exclude` keeps each entry with its reason, evidence and recheck date, logs removals, and rechecks due entries with a node benchmark, daily if `lrc-exclude timer on` was run. Healthy personal entries are dropped; shared ones are only proposed for removal. Format and options: [skills/lrc-nodes/references/exclusions.md](skills/lrc-nodes/references/exclusions.md). Set `EXCLUDE_NODES_FILE=FILE` to replace the group list, or `EXCLUDE_NODES_FILE=` to drop it.

## Skills

| Skill | Use |
|---|---|
| `lrc-cluster` | partitions, accounts, sbatch, MPI binding, modules, building software |
| `lrc-nodes` | where a job can start, waiting for N free nodes, slow and excluded nodes |
| `lrc-lammps` | LAMMPS modules, launch lines, benchmarking, provenance |
| `lrc-mdwatch` | waiting for jobs, job events, stall detection, failure diagnosis with [mdwatch](https://github.com/roncofaber/mdwatch) |
| `berkelium` | the LBNL Berkelium Kubernetes cluster: access, kubelogin, GPU pods, CephFS, ingress, Coder, manifest validation |
| `comodino-campaigns` | CoMoDInO campaign setup, decisions, engine validation, analysis |
| `comodino-chains` | checking, submitting and resuming CoMoDInO bundles and walker starts |
| `comodino-metadynamics` | CoMoDInO shared-walker metadynamics suites |

`skills/` holds one skill per piece of software or cluster topic, `workflows/` one per multi-step scientific workflow. The `comodino-*` skills drive [CoMoDInO](https://github.com/roncofaber/comodino), which is not public yet.

## Layout

```
bin/        one command per tool: a relative link to the script in its skill (install.sh puts them on PATH)
lib/lrc.sh  helpers every script sources: configuration, excluded nodes, partition discovery
etc/        site.conf: site defaults (group excluded-nodes list, preferred account, default partition, LAMMPS module)
skills/     one skill per cluster topic or piece of software: SKILL.md, references/, scripts/, assets/
workflows/  one skill per multi-step scientific workflow
tests/      run.sh (fake SLURM, CI) and site.sh (live cluster facts)
evals/      trigger cases for the skill descriptions
```

Settings come from the environment, then `~/.config/nano-lrc-skills/config` (same `NAME=value` lines as `etc/site.conf`), then `etc/site.conf`. Accounts, QOS and cores per node are discovered from your own SLURM associations, so the tools work for any user; charged partitions (`LRC_CHARGED_ACCOUNTS`) are refused unless `LRC_ALLOW_CHARGED=1`.

## Commands

Every command prints its usage with `-h`.

| Command | Skill | Does |
|---|---|---|
| `lrc-partitions` | `lrc-cluster` | your partitions with account, cores per node, QOS and whether they are charged |
| `lrc-xbatch` | `lrc-cluster` | `sbatch` that skips the excluded nodes and fills in the account and QOS of `-p PART` |
| `lrc-excluded-nodes` | `lrc-cluster` | the excluded nodes in effect, comma-separated; `-v` per node with its layer |
| `lrc-jobs` | `lrc-cluster` | your queued and running jobs under a folder |
| `lrc-resubmit` | `lrc-cluster` | resubmit pending jobs with their current batch script, keeping options and dependencies |
| `lrc-free-nodes` | `lrc-nodes` | usable idle nodes, pending jobs and free GPUs per partition; `-t` as a table |
| `lrc-node-window` | `lrc-nodes` | waits for N idle nodes of one partition, then runs queued submissions |
| `lrc-node-bench` | `lrc-nodes` | A/B benchmark of suspect nodes or a job's nodes, report of degraded nodes |
| `lrc-job-nodes` | `lrc-nodes` | Load, swap and CPU clock of each node of a running job, with the suspect nodes flagged |
| `lrc-pend-check` | `lrc-nodes` | Node states of a pending job's partition and the uncharged partitions that could start it now, with the `scontrol update` move command; `--move` runs it (mdwatch `pend_move`) |
| `lrc-exclude` | `lrc-nodes` | the excluded-nodes registry: add, remove, list, recheck, daily housekeeping |
| `lrc-lammps-engine` | `lrc-lammps` | module, resolved executable and sha256 of a LAMMPS build |
| `lrc-lammps-perf` | `lrc-lammps` | ranks, steps/s and ns/day from LAMMPS logs |
| `lrc-watchers` | `lrc-mdwatch` | running waits and watchers, last job events, watcher log tails; `--session` for a session-start hook; `--restore` restarts registered node-window watchers that a reboot killed |
| `lrc-resume` | `lrc-mdwatch` | after a login-node reboot: turn linger back on, start stopped timers, restore watchers; `--check` changes nothing |
| `bk-mcp` | `berkelium` | Berkelium admission rules and manifest validation through its MCP server |
| `comodino-submit-chain` | `comodino-chains` | submits one CoMoDInO bundle as one chain job |
| `comodino-submit-suite` | `comodino-metadynamics` | submits the stages of a shared-walker suite as one job |

## Checks

| Check | When | What |
|---|---|---|
| `tests/run.sh`, `./check.sh` | every push and PR (CI) | script behaviour, skill format, word budget, script conventions, links |
| `evals/triggers.sh` | by hand, after changing a description | each request in `evals/triggers.tsv` routes to the expected skill |
| `tests/site.sh` | monthly, on Lawrencium | the cluster facts in the skills still hold |

## Maintaining the shared copy

`/global/home/groups/nano/share/agent-skills` is a clone owned by its maintainer, whose scheduled job runs `git pull --ff-only && chmod -R g+rX .` in it every few hours and `tests/site.sh` monthly. To take it over, clone into the same path from your account and schedule both.

## License

[MIT](LICENSE)
