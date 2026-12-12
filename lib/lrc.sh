# shellcheck shell=bash
# Shared helpers for the skill scripts. Source it after the -h check:
#   source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
# Settings: environment > ~/.config/nano-lrc-skills/config > etc/site.conf.

LRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

lrc_load_config() {
    local v user_conf="${LRC_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/nano-lrc-skills/config}"
    declare -A env_set=()
    for v in $(compgen -v LRC_; compgen -v COMODINO_); do env_set[$v]=${!v}; done
    # shellcheck disable=SC1090,SC1091
    source "$LRC_ROOT/etc/site.conf"
    # shellcheck disable=SC1090
    [[ -r "$user_conf" ]] && source "$user_conf"
    for v in "${!env_set[@]}"; do printf -v "$v" '%s' "${env_set[$v]}"; done
    return 0
}
lrc_load_config

lrc_die() { echo "$(basename "$0"): $1" >&2; exit "${2:-2}"; }

# Nodes of a list file, one per line: "#" starts a comment, commas and blanks separate.
lrc_list_nodes() {
    [[ -n $1 && -r $1 ]] || return 0
    sed 's/#.*//' "$1" | tr -s ',\t ' '\n' | awk -v f="$1" '
        /^[A-Za-z0-9][A-Za-z0-9._-]*$/ && /[0-9]/ { print; next }
        NF { printf "warning: skipping invalid node name \"%s\" in %s\n", $0, f > "/dev/stderr" }' || true
}

# The excluded nodes as one comma-separated line (nothing if none): the group list (or EXCLUDE_NODES_FILE, which
# replaces it; empty means none) plus your personal list LRC_PERSONAL_EXCLUDE_FILE.
lrc_excluded_nodes() {
    local file
    if [[ -n ${EXCLUDE_NODES_FILE+set} ]]; then
        file=$EXCLUDE_NODES_FILE
        [[ -z $file || -r $file ]] || { echo "cannot read EXCLUDE_NODES_FILE=$file" >&2; return 2; }
    else
        file=${LRC_EXCLUDE_NODES_FILE:-}
    fi
    { lrc_list_nodes "$file"; lrc_list_nodes "${LRC_PERSONAL_EXCLUDE_FILE:-}"; } | awk '!seen[$0]++' | paste -sd, | grep . || true
}

# Node names of a SLURM hostlist or comma-separated list, one per line.
lrc_hostnames() {
    if [[ $1 == *\[* ]]; then scontrol show hostnames "$1"; else tr ',' '\n' <<< "$1" | grep .; fi
}

# One line per partition you can submit to: PARTITION ACCOUNT CORES QOS CHARGED(yes|no).
# CORES is the smallest core count per node; ACCOUNT prefers LRC_DEFAULT_ACCOUNT, then uncharged accounts.
lrc_partitions() {
    local assoc
    assoc=$(sacctmgr -nP show assoc user="$USER" format=partition,account,qos 2>/dev/null) || return 1
    [[ -n $assoc ]] || { echo "no SLURM associations for $USER" >&2; return 1; }
    sinfo -h -o '%P %c' 2>/dev/null | awk -v assoc="$assoc" -v pref="${LRC_DEFAULT_ACCOUNT:-}" \
        -v charged="${LRC_CHARGED_ACCOUNTS:-^$}" -v ignore=" ${LRC_IGNORE_PARTITIONS:-} " '
        BEGIN {
            n = split(assoc, rows, "\n")
            for (i = 1; i <= n; i++) {
                split(rows[i], f, "|")
                if (f[1] == "") continue
                acc[f[1], f[2]] = f[3]
                accts[f[1]] = accts[f[1]] " " f[2]
            }
        }
        {
            p = $1; sub(/\*$/, "", p); c = $2; sub(/\+$/, "", c)
            if (!(p in accts) || index(ignore, " " p " ")) next
            if (!(p in cores) || c + 0 < cores[p]) cores[p] = c + 0
        }
        END {
            for (p in cores) {
                m = split(accts[p], list, " "); best = ""
                for (i = 1; i <= m; i++) if (list[i] == pref) best = pref
                if (best == "") for (i = 1; i <= m; i++) if (list[i] !~ charged && (best == "" || list[i] < best)) best = list[i]
                if (best == "") for (i = 1; i <= m; i++) if (best == "" || list[i] < best) best = list[i]
                q = split(acc[p, best], qs, ","); qos = qs[1]
                for (i = 1; i <= q; i++) if (qs[i] ~ /_normal$/) { qos = qs[i]; break }
                for (i = 1; i <= q; i++) if (qs[i] == "normal") qos = "normal"
                print p, best, cores[p], qos, (best ~ charged ? "yes" : "no")
            }
        }' | sort
}

# lrc_partition PART: its lrc_partitions line, or exit 2. Charged partitions need LRC_ALLOW_CHARGED=1.
lrc_partition() {
    local line
    line=$(lrc_partitions | awk -v p="$1" '$1 == p') || true
    [[ -n $line ]] || lrc_die "no partition $1 for $USER (see lrc-partitions -a)"
    if [[ $(awk '{print $5}' <<< "$line") == yes && ${LRC_ALLOW_CHARGED:-} != 1 ]]; then
        lrc_die "$1 is charged to $(awk '{print $2}' <<< "$line"): get the user's approval, then set LRC_ALLOW_CHARGED=1"
    fi
    echo "$line"
}

# Watcher registry: one entry per lrc-node-window log, on NFS, so a watcher lost with its login node can be
# restored on another (lrc-watchers --restore). Entries are bash assignments written with printf %q.
lrc_registry_dir() { echo "${XDG_STATE_HOME:-$HOME/.local/state}/nano-lrc-skills/watchers"; }
lrc_registry_entry() { echo "$(lrc_registry_dir)/$(printf '%s' "$1" | md5sum | cut -c1-16).watcher"; }
lrc_boot_id() { cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown; }

# "alive", "dead BOOT_ID" or "unreachable" for watcher PID on HOST (ssh for another host)
# start time of a process in clock ticks since boot, or nothing; with the boot id it names one process
lrc_pid_start() { sed -n 's/.*) [A-Za-z] \([0-9-]* \)\{18\}\([0-9]*\) .*/\2/p' "/proc/$1/stat" 2>/dev/null; }

# lrc_watcher_state HOST PID [PID_START]: alive when that PID runs a node window watcher (started at PID_START
# when given), else "dead BOOT_ID" or "unreachable"
lrc_watcher_state() {
    local host=$1 pid=$2 start=${3:-} probe out
    if [[ $start =~ ^[0-9]+$ ]]; then
        probe="b=\$(cat /proc/sys/kernel/random/boot_id 2>/dev/null); s=\$(sed -n 's/.*) [A-Za-z] \\([0-9-]* \\)\\{18\\}\\([0-9]*\\) .*/\\2/p' /proc/$pid/stat 2>/dev/null); if [ \"\$s\" = $start ]; then echo alive; else echo dead \$b; fi"
    else
        probe="b=\$(cat /proc/sys/kernel/random/boot_id 2>/dev/null); if grep -qaE 'node[_-]window' /proc/$pid/cmdline 2>/dev/null; then echo alive; else echo dead \$b; fi"
    fi
    if [[ $host == "$(hostname -s)" || $host == "$(hostname)" ]]; then
        out=$(bash -c "$probe")
    else
        [[ $host == *.* || -z $(hostname -d 2>/dev/null) ]] || host="$host.$(hostname -d)"
        out=$(timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR "$host" "$probe" 2>/dev/null | tail -n 1) || out=""
    fi
    [[ $out == alive || $out == dead* ]] && echo "$out" || echo unreachable
}


# lrc_node_counts PART: "IDLE ALLOC MIXED UNAVAILABLE TOTAL DOWN DRAIN" from sinfo. IDLE is the exact "idle" state minus
# the excluded nodes; UNAVAILABLE is everything else (drained, down, reserved, idle*, excluded); DOWN and DRAIN
# are the subsets in a down or drain(ing/ed) state.
lrc_node_counts() {
    local excluded
    excluded=$(lrc_excluded_nodes | tr ',' ' ') || return 2
    sinfo -h -N -p "$1" -O 'NodeList:60,StateCompact:20' | sort -u | awk -v excluded="$excluded" '
        BEGIN { n = split(excluded, list, " "); for (i = 1; i <= n; i++) skip[list[i]] = 1 }
        {
            total++
            if ($2 == "idle" && !($1 in skip)) idle++
            else if ($2 ~ /^alloc/) alloc++
            else if ($2 ~ /^mix/) mixed++
            else unavailable++
            if ($2 ~ /^down/) down++
            if ($2 ~ /^dr(ain|ng)/) drain++
        }
        END { printf "%d %d %d %d %d %d %d\n", idle, alloc, mixed, unavailable, total, down, drain }'
}
