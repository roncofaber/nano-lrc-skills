# Site limits and lookups for agents

Sources: [Using AI Agents on Lawrencium](https://scienceit-docs.lbl.gov/hpc/ai-tools/ai-agents/), [Lawrencium skill](https://scienceit-docs.lbl.gov/hpc/ai-tools/lawrencium-skill/).

## Limits

- Keep at most 100 jobs per user, pending and running combined. SLURM accepts more (QOS `normal` allows 1000 submitted), but Science IT asks for 100 because large bursts slow the scheduler for everyone. Each array task counts as a job: submit larger sweeps in batches as earlier jobs end.
- Never run a recursive traversal (`find`, `du`, `grep -r`, `ls -R`, glob-based search tools) on `/`, `/global`, `/global/home`, `/global/software`, `/global/scratch` or another shared directory: these trees hold millions of files shared by every user. Inside a project directory, bound it with `-maxdepth` and an exact subpath.
- Home quota is 30 GB; project data goes on `/global/scratch/users/$USER/`.

## Lookups

- Find software with `module av NAME` and `module spider NAME`, not by searching the software tree.
- Science IT publishes a Claude Code plugin that answers general Lawrencium and Einsteinium questions (accounts, Slurm, modules, Open OnDemand, transfers) from the live docs; the nano conventions in these skills take precedence where they are more specific:

```bash
claude plugin marketplace add lbnl-science-it/scienceit-docs
claude plugin install lawrencium-hpc@scienceit-docs
```
