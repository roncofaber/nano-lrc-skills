# Agent instructions

This repo holds agent skills and the command-line tools they use for the nano group on Lawrencium. Read [CONTRIBUTING.md](CONTRIBUTING.md) before changing a skill or tool; its rules are enforced by `check.sh`. The README "Layout" section maps the repo.

## Before saying a change is done

```bash
bash tests/run.sh && ./check.sh
```

Both must pass. After changing any skill `description`, also run `evals/triggers.sh` (one model call per case) and add cases to `evals/triggers.tsv` for a new skill. After a change to a tool or a skill body is deployed, run `evals/usage.sh` (an agent works each task in `evals/usage.tsv` on the real cluster, with submissions caught, and reports friction) and fix what it reports; add a case for a new tool.

## Rules that are easy to miss

- Never edit `/global/home/groups/nano/share/agent-skills`; it is the shared deployment and only updates from `main` by fast-forward. Work in a clone and open a PR.
- A tool is a script in its skill's `scripts/` plus a relative link in `bin/` (`lrc-*` for cluster tools); the skill names the command. List it in the README command table and test it in `tests/run.sh` (fake `sbatch`, `sinfo`, `squeue`, `sacctmgr` on PATH).
- Tools take site values from `etc/site.conf` through `lib/lrc.sh` and per-user values (accounts, QOS, cores) from SLURM; never hard-code them in a script or template. Scripts never look for each other: shared logic goes in `lib/lrc.sh`.
- Running jobs and old campaign copies call scripts by their paths under the shared checkout: never move or rename a script; add a new one instead.
- A new cluster fact stated in a skill gets a check in `tests/site.sh`.
- No personal paths, accounts other than `nano` (and only in `etc/site.conf` or as examples), or credentials in skills or tools. Personal conventions go in the user's own `$USER-lrc` skill, not here.
- Keep each `SKILL.md` body at most 700 words; move detail to `references/` or split the skill by task.
- When adding, renaming or removing a skill or command, update the README tables and tell the user that everyone must rerun `install.sh`.
- Keep the repo agent-neutral: instructions live in `AGENTS.md` (`CLAUDE.md` only imports it), and skills name no agent except where a step is agent-specific.
