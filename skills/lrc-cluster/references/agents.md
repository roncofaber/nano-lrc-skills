# Site limits and lookups for agents

Sources: [Using AI Agents on Lawrencium](https://github.com/lbnl-science-it/scienceit-docs/blob/main/docs/hpc/ai-tools/ai-agents.md), [storage quotas](https://github.com/lbnl-science-it/scienceit-docs/blob/main/docs/hpc/index.md), [status](https://github.com/lbnl-science-it/scienceit-docs/blob/main/docs/hpc/status.md).

## Limits

- Keep at most 100 jobs per user, pending and running combined. SLURM accepts more (QOS `normal` allows 1000 submitted), but Science IT asks for 100 because large bursts slow the scheduler for everyone. Each array task counts as a job: submit larger sweeps in batches as earlier jobs end.
- Never run a recursive traversal (`find`, `du`, `grep -r`, `ls -R`, glob-based search tools) on `/`, `/global`, `/global/home`, `/global/software`, `/global/scratch` or another shared directory: these trees hold millions of files shared by every user. Inside a project directory, bound it with `-maxdepth` and an exact subpath.
- Home quota is 30 GB; project data goes on `/global/scratch/users/$USER/`.
- Agents and `mdwatch` run on login nodes; Science IT's advice to run agents inside compute-node jobs is not followed here, because a job's time limit ends the agent and breaks continuous oversight. Computation still goes in jobs.

## Lookups

- Find software with `module av NAME` and `module spider NAME`, not by searching the software tree.
- For general Lawrencium and Einsteinium questions (accounts, Slurm, modules, Open OnDemand, transfers), read the Markdown source of the Science IT docs, `docs/` in [lbnl-science-it/scienceit-docs](https://github.com/lbnl-science-it/scienceit-docs) (raw files on `raw.githubusercontent.com`); the nano conventions in these skills take precedence where they are more specific.
- Cluster incidents and maintenance: [lawrencium.statuspage.io](https://lawrencium.statuspage.io) (draft) and the [HPC service announcements](https://it.lbl.gov/service/scienceit/high-performance-computing/status/).
