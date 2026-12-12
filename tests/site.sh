#!/bin/bash
# Checks the cluster facts the skills state against live Lawrencium: partition cores and accounts in the lrc-cluster
# table (against lrc-partitions), the paths in etc/site.conf, GPU nodes, every lammps module the skills name, the Lmod default, group paths,
# the Berkelium admission rules the berkelium skill states, and the age of measured reference rates. Run on an LRC login node as a nano member, e.g. monthly from a timer.
# usage: tests/site.sh
# Prints "ok", "DRIFT" (a skill states something false: fix the skill) or "STALE" (re-measure) lines; exits 1 on DRIFT.
set -uo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
drift=0
ok() { echo "ok    $1"; }
bad() { echo "DRIFT $1"; drift=1; }
expect() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1: skills say [$3], cluster says [$2]"; fi; }

expect "SLURM version" "$(sinfo --version | grep -oE '[0-9]+\.[0-9]+' | head -1)" "$(grep -oE 'SLURM [0-9]+\.[0-9]+' "$repo/skills/lrc-cluster/SKILL.md" | cut -d' ' -f2)"

# the partition table of lrc-cluster against live discovery (lrc-partitions)
live=$(bash "$repo/skills/lrc-cluster/scripts/partitions.sh" -a)
while read -r part account cores; do
    expect "$part account and cores" "$(awk -v p="$part" '$1 == p {print $2, $3}' <<< "$live")" "$account $cores"
done < <(awk -F'|' '$2 ~ /`[a-z0-9_]+`/ && $3 ~ /`[a-z0-9_]+`/ && $4 ~ /[0-9]/ {
        gsub(/[` ]/, "", $2); gsub(/[` ]/, "", $3); gsub(/ /, "", $4); print $2, $3, $4 }' "$repo/skills/lrc-cluster/SKILL.md")

expect "multi-partition sbatch refused" "$(sbatch --test-only -p etna,etna_c40 -A nano -N 1 -t 1 --wrap=true 2>&1 | grep -c 'Multiple partition job request not supported')" "1"
expect "etna_gpu V100 nodes have 2 GPUs" "$(sinfo -h -N -p etna_gpu -o %G | grep V100 | sort -u)" "gpu:V100:2"
expect "QOS normal allows 1000 submitted jobs" "$(sacctmgr -nP show qos normal format=maxsubmitpu)" "1000"
usable_k80=$(sinfo -h -N -p etna_gpu -t idle,mix,alloc -o %G | grep -c K80)
expect "etna_gpu K80 nodes unusable" "$usable_k80" "0"

# Outside a login shell (autosync under systemd) /etc/profile.d/modules.sh gives Tcl Environment Modules, which cannot read Lua modulefiles.
[[ -n "${LMOD_CMD:-}" ]] || source /usr/share/lmod/lmod/init/bash
module use /global/home/groups-sw/nano/modulefiles/rocky-8.x86_64
available=$(module -t avail lammps 2>&1)
for mod in $(grep -rhoE 'lammps/(old/)?[0-9]{8}[a-z0-9]*-[a-z0-9]+' "$repo"/skills "$repo"/workflows --include='*.md' | sort -u); do
    grep -qx "$mod" <<< "$available" && ok "module $mod exists" || bad "module $mod no longer exists"
done
grep -qx "$(sed -n 's/^LRC_LAMMPS_MODULE=//p' "$repo/etc/site.conf")" <<< "$available" && ok "site.conf LAMMPS module exists" || bad "site.conf LRC_LAMMPS_MODULE no longer exists"
module show lammps >/dev/null 2>&1 && bad "a bare 'module load lammps' now resolves; lrc-lammps says it has no default" || ok "bare lammps module has no default"

source "$repo/lib/lrc.sh"
for path in "$LRC_EXCLUDE_NODES_FILE" /global/home/groups-sw/nano/modulefiles/rocky-8.x86_64 /global/home/groups-sw/nano/software/rocky-8.x86_64 \
        /global/home/groups/nano/share/agent-skills/install.sh \
        /global/home/groups/nano/share/mdwatch/bin/mdwatch \
        /global/home/groups/nano/share/mdwatch/examples/opencode-agent.sh; do
    [[ -e $path ]] && ok "exists $path" || bad "missing $path"
done

# LRC_BIGMEM_PARTITIONS (lrc-pend-check offers them last) must exist and hold more memory per node than the median of the other uncharged partitions
part_mem() { sinfo -h -p "$1" -o %m | tr -d '+' | sort -n | head -n 1; }
others=$(lrc_partitions | awk '$5 == "no" {print $1}' | grep -vxF -f <(tr ' ' '\n' <<< "$LRC_BIGMEM_PARTITIONS"))
median=$(for p in $others; do part_mem "$p"; done | sort -n | awk '{v[NR] = $1} END {print v[int((NR + 1) / 2)]}')
for part in $LRC_BIGMEM_PARTITIONS; do
    mem=$(part_mem "$part")
    if [[ -z $mem ]]; then bad "bigmem partition $part is not in sinfo"
    elif (( mem > ${median:-0} )); then ok "bigmem partition $part has $mem MB, above the $median MB median of the others"
    else bad "bigmem partition $part has $mem MB, not above the $median MB median of the others"; fi
done

bk="$repo/skills/berkelium/scripts/bk.sh"
if rules=$(bash "$bk" rules 2>/dev/null); then
    for name in nvidia.com/h100 nvidia.com/a100 nvidia.com/a40 amd.com/gpu nvidia-h100 mig.nvidia.com "storageClassName: cephfs"; do
        grep -qF "$name" <<< "$rules" && ok "berkelium rules mention $name" || bad "berkelium rules no longer mention $name"
    done
    pvc=$'apiVersion: v1\nkind: PersistentVolumeClaim\nmetadata: {name: p}\nspec: {storageClassName: ceph-rbd, accessModes: [ReadWriteOnce], resources: {requests: {storage: 1Gi}}}'
    grep -q cephfs-storageclass-required <<< "$(bash "$bk" validate - <<< "$pvc")" && ok "berkelium validator rejects ceph-rbd" || bad "berkelium validator accepts ceph-rbd; berkelium says cephfs only"
else
    bad "berkelium MCP server unreachable"
fi

measured=$(grep -oE 'Reference rates \([0-9]{4}-[0-9]{2}' "$repo/skills/lrc-nodes/assets/node_bench.sbatch" | grep -oE '[0-9]{4}-[0-9]{2}')
age_days=$(( ($(date +%s) - $(date -d "$measured-01" +%s)) / 86400 ))
if (( age_days > 180 )); then echo "STALE node_bench reference rates measured $measured"; else ok "node_bench reference rates from $measured"; fi

exit $drift
