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
- `lrc-exclude recheck` prints the plan; `-x` submits a `lrc-node-bench` pair per due entry against an idle node of the same partition that is on no list. State lives in `${XDG_STATE_HOME:-~/.local/state}/nano-lrc-skills/`.
- `lrc-exclude housekeep` collects finished rechecks, then submits the due ones. `lrc-exclude timer on` runs it daily as a systemd user timer (log: `housekeep.log` in the state folder).
- Healthy personal entry: removed and logged. Healthy shared entry: status `propose-remove` and a `PROPOSE` line in the log; removing it needs the user (`LRC_EDIT_SHARED=1 lrc-exclude remove -s -m WHY NODE`). Degraded entry: kept, recheck date moved on. A recheck without a result retries the next day.
- Shared entries are rechecked only with `LRC_RECHECK_SHARED=1` (the list maintainer's config); charged partitions only with `LRC_RECHECK_CHARGED=1` or `LRC_ALLOW_CHARGED=1`.
