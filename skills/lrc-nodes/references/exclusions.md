# Excluded-nodes registry

Two lists, applied together by every submitting tool (`lrc-xbatch`, `lrc-free-nodes`, `lrc-node-window`, `lrc-node-bench` references, the CoMoDInO submitters):

| Layer | File | Who edits it |
|---|---|---|
| shared | `LRC_EXCLUDE_NODES_FILE` (`etc/site.conf`) | `lrc-exclude add -s`, only with `LRC_EDIT_SHARED=1` after the user agreed |
| personal | `LRC_PERSONAL_EXCLUDE_FILE`, default `~/.config/nano-lrc-skills/excluded_nodes` | `lrc-exclude add`, and housekeeping |

`EXCLUDE_NODES_FILE=FILE` replaces the shared layer for one command (`EXCLUDE_NODES_FILE=` drops it). `lrc-excluded-nodes -v` prints each node with its layer.

## Entry format

One node per line; the comment holds `key=value` fields, values with spaces in double quotes:

```
n0358.lr6  # partition=lr6 added=2026-12-09 by=alice recheck=2027-01-08 reason="DEGRADED 32% of best" evidence="job:28643241 DIR"
```

Readers take the first word of each line as the node and ignore the comment, so old copies of the tools keep working. A legacy line (`node  # free text`) counts as due, with the text as its reason; its first recheck rewrites it in this format. Tokens that are not node names (no digit, or a leading `-`) are skipped with a warning.

Each removal, addition and recheck result is appended to `LIST.history` (`TIME ACTION NODE by=USER ...`), so a node that keeps coming back shows there.

## Recheck and housekeeping

- An entry is `due` on its recheck date (`LRC_RECHECK_DAYS`, default 30, or `add -d DAYS`).
- `lrc-exclude recheck` prints the plan; `-x` submits a `lrc-node-bench` pair per due entry, only while the node and an unlisted reference node of its partition are both `idle`, with `sbatch --deadline=$LRC_RECHECK_DEADLINE` (default `now+30minutes`). A busy node is skipped until a later pass, unless `-q` queues it: then a node and reference that are up (`mix`, `alloc`) get pinned benches with `--deadline=$LRC_RECHECK_QUEUE_DEADLINE` (default `now+2days`), which housekeep leaves pending and collects when they finish. State lives in `${XDG_STATE_HOME:-~/.local/state}/nano-lrc-skills/`.
- `lrc-exclude housekeep` cancels recheck jobs still pending (not queued ones), collects finished ones, then submits the due ones. `lrc-exclude timer on` runs it every 4 hours as a systemd user timer (log: `housekeep.log` in the state folder).
- A result needs both nodes benched. Healthy personal entry: removed and logged. Healthy shared entry: status `propose-remove` and a `PROPOSE` line in the log, or removed and logged with `LRC_AUTOREMOVE_SHARED=1`. Degraded entry: kept, recheck date moved on by `LRC_RECHECK_DAYS`. A recheck without a result retries a day later, so each entry gets at most one bench a day.
- Shared entries are rechecked only with `LRC_RECHECK_SHARED=1` (the list maintainer's config); charged partitions only with `LRC_RECHECK_CHARGED=1` or `LRC_ALLOW_CHARGED=1`.
