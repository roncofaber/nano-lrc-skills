#!/bin/bash
set -u
export EXCLUDE_NODES_FILE= LRC_PERSONAL_EXCLUDE_FILE= LRC_CONFIG=/dev/null COMODINO_ENV_BIN=/env/bin
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
export XDG_STATE_HOME="$tmp/xdg-state"
trap 'rm -rf "$tmp"' EXIT
failures=0 total=0

check() {
    total=$((total + 1))
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got [$2] want [$3]"; failures=$((failures + 1)); fi
}

skill() {
    local dir="$1/$2" name="${3:-$(basename "$2")}" desc="${4:-Use when testing.}"
    mkdir -p "$dir"
    printf -- '---\nname: %s\ndescription: %s\n---\n\n# Test\n' "$name" "$desc" > "$dir/SKILL.md"
}

# check.sh
root="$tmp/check"
skill "$root" skills/lrc-good
skill "$root" workflows/good-flow
"$repo/check.sh" "$root" >/dev/null; check "valid tree passes" "$?" "0"

skill "$root" skills/lrc-wrong lrc-other
"$repo/check.sh" "$root" | grep -q "skills/lrc-wrong: frontmatter name != directory"; check "name mismatch reported" "$?" "0"
rm -rf "$root/skills/lrc-wrong"

skill "$root" skills/Bad_Name Bad_Name
"$repo/check.sh" "$root" | grep -q "skills/Bad_Name: invalid name"; check "invalid name reported" "$?" "0"
rm -rf "$root/skills/Bad_Name"

skill "$root" skills/lrc-block lrc-block ">"
"$repo/check.sh" "$root" | grep -q "skills/lrc-block: description must be a single line"; check "block scalar rejected" "$?" "0"
rm -rf "$root/skills/lrc-block"

skill "$root" skills/lrc-long lrc-long "Use when $(printf 'x%.0s' {1..1025})"
"$repo/check.sh" "$root" | grep -q "skills/lrc-long: description over 1024 characters"; check "long description rejected" "$?" "0"
rm -rf "$root/skills/lrc-long"

skill "$root" skills/lrc-what lrc-what "Runs things."
"$repo/check.sh" "$root" | grep -q 'skills/lrc-what: description must start with "Use when"'; check "description without trigger rejected" "$?" "0"
rm -rf "$root/skills/lrc-what"

skill "$root" skills/lrc-big
printf 'word %.0s' {1..701} >> "$root/skills/lrc-big/SKILL.md"
"$repo/check.sh" "$root" | grep -q "skills/lrc-big: SKILL.md body has"; check "oversized body rejected" "$?" "0"
rm -rf "$root/skills/lrc-big"

skill "$root" workflows/lrc-good
"$repo/check.sh" "$root" | grep -q "name also used by"; check "duplicate name rejected" "$?" "0"
rm -rf "$root/workflows/lrc-good"

echo 'see /global/home/users/someone/x and ~/mySoftwares/y' >> "$root/skills/lrc-good/SKILL.md"
out="$("$repo/check.sh" "$root")"
grep -q "personal path: .*/global/home/users/someone" <<< "$out"; check "user home path rejected" "$?" "0"
grep -q "personal path: .*~/mySoftwares" <<< "$out"; check "mySoftwares rejected" "$?" "0"
skill "$root" skills/lrc-good
echo 'scratch is /global/scratch/users/$USER and /global/home/users/$USER' >> "$root/skills/lrc-good/SKILL.md"
"$repo/check.sh" "$root" >/dev/null; check "\$USER paths allowed" "$?" "0"

echo 'read [ref](references/missing.md) and [web](https://example.org)' >> "$root/skills/lrc-good/SKILL.md"
out="$("$repo/check.sh" "$root")"
grep -q "broken link in SKILL.md: references/missing.md" <<< "$out"; check "broken link rejected" "$?" "0"
grep -q "example.org" <<< "$out"; check "web links ignored" "$?" "1"
mkdir -p "$root/skills/lrc-good/references" && touch "$root/skills/lrc-good/references/missing.md"
"$repo/check.sh" "$root" >/dev/null; check "existing link passes" "$?" "0"

mkdir -p "$root/skills/lrc-good/assets"
printf '#!/bin/bash\nif true; then\n' > "$root/skills/lrc-good/assets/broken.sbatch"
"$repo/check.sh" "$root" | grep -q "shell syntax error in assets/broken.sbatch"; check "broken asset script rejected" "$?" "0"
rm "$root/skills/lrc-good/assets/broken.sbatch"

printf '#!/bin/bash\necho hi\n' > "$root/skills/lrc-good/assets/tool.sh"
"$repo/check.sh" "$root" | grep -q "assets/tool.sh: shell scripts go in scripts/"; check "script outside scripts/ rejected" "$?" "0"
rm "$root/skills/lrc-good/assets/tool.sh"
mkdir -p "$root/skills/lrc-good/scripts"
printf '#!/bin/bash\n# Does a thing.\necho hi\n' > "$root/skills/lrc-good/scripts/tool.sh"
out="$("$repo/check.sh" "$root")"
grep -q "scripts/tool.sh: no '# usage:' header line" <<< "$out"; check "script without usage rejected" "$?" "0"
grep -q "scripts/tool.sh: -h does not print the usage" <<< "$out"; check "script without -h rejected" "$?" "0"
grep -q "scripts/tool.sh is not mentioned in SKILL.md" <<< "$out"; check "unlisted script rejected" "$?" "0"
printf '#!/bin/bash\n# Does a thing.\n# usage: lrc-tool\n[[ ${1:-} == -h ]] && { echo "usage: lrc-tool"; exit 0; }\n' > "$root/skills/lrc-good/scripts/tool.sh"
chmod +x "$root/skills/lrc-good/scripts/tool.sh"
echo 'Run `lrc-tool` (`scripts/tool.sh`).' >> "$root/skills/lrc-good/SKILL.md"
"$repo/check.sh" "$root" | grep -q "scripts/tool.sh has no command in bin/"; check "script without a bin command rejected" "$?" "0"
mkdir -p "$root/bin" && ln -s ../skills/lrc-good/scripts/tool.sh "$root/bin/lrc-tool"
"$repo/check.sh" "$root" >/dev/null; check "conforming script passes" "$?" "0"

# submit_chain.sh
sub="$repo/workflows/comodino-chains/scripts/submit_chain.sh"
fake="$tmp/fakebin" camp="$tmp/scratch/06_kbr_pt111_f"
mkdir -p "$fake" "$camp/03_interface/03_br_pt111/r01/01_prepare" "$camp/03_interface/03_br_pt111/r02/03_walker_starts/w07" \
    "$camp/02_bulk/09_kbr_40pairs/r01/02_observe" "$camp/03_interface/03_br_pt111/r01/01_prepare/w01"
printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$fake/sbatch"; chmod +x "$fake/sbatch"
# partition discovery: associations (etna also has a second account) and per-partition cores
cat > "$fake/sacctmgr" <<'SH'
#!/bin/bash
printf '%s\n' 'etna|etna|normal' 'etna|nano|normal' 'etna_bigmem|nano|normal' 'etna_c40|nano|normal' 'dirac1|dirac1|normal' \
    'lr6|ac_nanotheory|lr6_lowprio,lr_debug,lr_normal' 'ood_inter|nano|lr_interactive'
SH
cat > "$fake/sinfo" <<'SH'
#!/bin/bash
if [[ "$*" == *"%P %c"* ]]; then
    printf '%s\n' 'etna* 24' 'etna_bigmem 32' 'etna_c40 40' 'dirac1 24' 'lr6 32+' 'lr6 40' 'ood_inter 16+' 'other 64'
    exit 0
fi
[[ -x "${0%/*}/sinfo.nodes" ]] && exec "${0%/*}/sinfo.nodes" "$@"
SH
chmod +x "$fake/sacctmgr" "$fake/sinfo"
submit() { PATH="$fake:$PATH" bash "$sub" "$@"; }
out="$(submit "$camp/03_interface/03_br_pt111/r01/01_prepare")"
grep -qx -- "--job-name=06i-brpt111-p01" <<< "$out"; check "bundle job name" "$?" "0"
grep -q "RECORDS=$camp/03_interface/03_br_pt111/r01/records/01_prepare," <<< "$out"; check "bundle records" "$?" "0"
out="$(submit "$camp/02_bulk/09_kbr_40pairs/r01/02_observe" nvt_sample)"
grep -qx -- "--job-name=06b-kbr40p-o02" <<< "$out"; check "bulk observe job name" "$?" "0"
out="$(submit "$camp/03_interface/03_br_pt111/r02/03_walker_starts/w07" nvt_sample)"
grep -qx -- "--job-name=06i-brpt111-w07r02" <<< "$out"; check "branch job name" "$?" "0"
grep -q "RECORDS=$camp/03_interface/03_br_pt111/r02/records/03_walker_starts/w07," <<< "$out"; check "branch records" "$?" "0"
grep -q "START_STAGE=nvt_sample,CODE=$camp/99_jobs/comodino" <<< "$out"; check "branch code pin" "$?" "0"
grep -q -- "--comment=mdwatch:stall=30,watch=$camp/03_interface/03_br_pt111/r02/03_walker_starts/w07" <<< "$out"; check "branch watch" "$?" "0"
submit "$camp/03_interface/03_br_pt111/r01/01_prepare/w01" >/dev/null 2>&1; check "branch of a non-walker bundle rejected" "$?" "2"

# submit_suite.sh
suite_sub="$repo/workflows/comodino-metadynamics/scripts/submit_suite.sh"
suite="$camp/03_interface/03_br_pt111/r01/04_metadynamics"
mkdir -p "$suite"
printf '{"schema_version": 2, "walkers": ["w01", "w02", "w03"], "launch": "lammps_partition"}' > "$suite/suite.json"
ssubmit() { PATH="$fake:$PATH" bash "$suite_sub" "$@"; }
out="$(ssubmit "$suite" metadynamics)"
grep -qx -- "--job-name=06i-brpt111-m" <<< "$out"; check "suite job name" "$?" "0"
grep -qx -- "--nodes=3" <<< "$out"; check "suite one node per walker" "$?" "0"
grep -qx -- "--account=nano" <<< "$out"; check "suite etna prefers the site account" "$?" "0"
grep -q "SUITE=$suite,STAGE=metadynamics,CODE=$camp/99_jobs/comodino" <<< "$out"; check "suite exports" "$?" "0"
grep -qx -- "--ntasks-per-node=24" <<< "$out"; check "suite etna 24 cores" "$?" "0"
out="$(ssubmit "$suite" wall_ramp dirac1)"
grep -qx -- "--account=dirac1" <<< "$out"; check "suite dirac1 account" "$?" "0"
out="$(ssubmit "$suite" wall_ramp etna_bigmem)"
grep -qx -- "--ntasks-per-node=32" <<< "$out"; check "suite bigmem 32 cores" "$?" "0"
out="$(ssubmit "$suite" wall_ramp etna_c40)"
grep -qx -- "--ntasks-per-node=40" <<< "$out"; check "suite c40 40 cores" "$?" "0"
grep -q -- "--exclude" <<< "$out"; check "no exclude without a file" "$?" "1"
printf 'n0001.etna0,n0068.etna0\nn0214.etna0\n' > "$tmp/excluded.dat"
out="$(EXCLUDE_NODES_FILE="$tmp/excluded.dat" ssubmit "$suite" metadynamics)"
grep -qx -- "--exclude=n0001.etna0,n0068.etna0,n0214.etna0" <<< "$out"; check "multi-line exclude list flattened" "$?" "0"
out="$(ssubmit "$suite" wall_ramp,wall_relax,metadynamics etna_bigmem)"
grep -q "STAGE=wall_ramp,wall_relax,metadynamics," <<< "$out"; check "stage list passed to one job" "$?" "0"
grep -qx -- "--job-name=06i-brpt111-wwm" <<< "$out"; check "stage list job name" "$?" "0"
ssubmit "$suite" wall_ramp,production >/dev/null 2>&1; check "unknown stage in list rejected" "$?" "2"
grep -q 'for stage in ${STAGE//,/ }' "$repo/workflows/comodino-metadynamics/assets/suite_stage.sbatch"; check "suite job runs the stage list in order" "$?" "0"
ssubmit "$suite" production >/dev/null 2>&1; check "unknown suite stage rejected" "$?" "2"
ssubmit "$suite" metadynamics lr6 >/dev/null 2>&1; check "charged partition rejected" "$?" "2"
out="$(LRC_ALLOW_CHARGED=1 ssubmit "$suite" metadynamics lr6)"
grep -qx -- "--qos=lr_normal" <<< "$out"; check "approved charged partition gets its account QOS" "$?" "0"
COMODINO_ENV_BIN= ssubmit "$suite" metadynamics >/dev/null 2>&1; check "suite without an env bin rejected" "$?" "2"
printf '{"schema_version": 1, "walkers": ["w01"]}' > "$suite/suite.json"
ssubmit "$suite" metadynamics >/dev/null 2>&1; check "schema 1 suite rejected" "$?" "1"

# node_window.sh
window="$repo/skills/lrc-nodes/scripts/node_window.sh"
cat > "$fake/sinfo.nodes" <<'SH'
#!/bin/bash
for a in "$@"; do [[ $prev == -p ]] && part=$a; prev=$a; done
case $part in
    etna) printf 'n1.etna0 idle\nn2.etna0 idle\nn3.etna0 idle*\nn4.etna0 alloc\nn5.etna0 idle\n' ;;
    big) printf 'b1 idle\nb2 idle\n' ;;
esac
SH
chmod +x "$fake/sinfo.nodes"
nwin() { PATH="$fake:$PATH" bash "$window" "$@"; }
out="$(nwin -n 3 -p big,etna -i 1 -t 0 2>/dev/null)"; rc=$?
check "window opens" "$rc" "0"
check "exact idle only, stdout is the window line only" "$out" "WINDOW etna n1.etna0,n2.etna0,n5.etna0"
check "no window prints nothing on stdout" "$(nwin -n 9 -p big -i 1 -t 0 2>/dev/null)" ""
printf 'n2.etna0\n' > "$tmp/excl"
nwin -n 3 -p etna -x "$tmp/excl" -i 1 -t 0 >/dev/null; check "excluded nodes not counted" "$?" "124"
nwin -n 2 -p big -l "$tmp/window.log" -i 1 -t 0 >/dev/null
grep -q "WINDOW big b1,b2" "$tmp/window.log"; check "window logged" "$?" "0"
nwin -p etna >/dev/null 2>&1; check "count required" "$?" "2"

# node_window.sh queue: one command per window, run with the window in the environment, then the next
printf '%s\n' 'echo "first $WINDOW_PARTITION $WINDOW_NODES" >> "$Q_OUT"' 'echo second >> "$Q_OUT"' > "$tmp/queue"
Q_OUT="$tmp/q.out" nwin -n 2 -p big -q "$tmp/queue" -l "$tmp/q.log" -i 0 -t 5 >/dev/null; rc=$?
check "queue drained exits 0" "$rc" "0"
check "queue commands run in order with the window" "$(cat "$tmp/q.out")" "$(printf 'first big b1,b2\nsecond')"
check "queue file emptied" "$(wc -l < "$tmp/queue")" "0"
grep -q "RUN echo second" "$tmp/q.log"; check "queue command logged" "$?" "0"
# pidfile: present while running, a second watcher on the same log refused, kill stops it and removes the file
nwin -n 9 -p big -l "$tmp/pid.log" -i 30 -t 600 >/dev/null & wpid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$tmp/pid.log.pid" ]] && break; sleep 0.2; done
check "pidfile holds the watcher PID" "$(ps -o args= -p "$(cat "$tmp/pid.log.pid" 2>/dev/null)" | grep -c node_window)" "1"
nwin -n 9 -p big -l "$tmp/pid.log" -i 30 -t 600 >/dev/null 2>&1; check "second watcher on the same log refused" "$?" "2"
kill "$(cat "$tmp/pid.log.pid")"; wait "$wpid" 2>/dev/null
check "kill stops the watcher and removes the pidfile" "$(test -e "$tmp/pid.log.pid"; echo $?)" "1"
printf 'false\n' > "$tmp/queue"
nwin -n 2 -p big -q "$tmp/queue" -l "$tmp/q.log" -i 0 -t 5 >/dev/null
grep -q "EXIT 1 false" "$tmp/q.log"; check "failed queue command logged" "$?" "0"

# watcher registry: kill is forgotten, a reboot is restored with the remaining timeout, a live remote watcher blocks
watchers="$repo/skills/lrc-mdwatch/scripts/watchers.sh"
printf '#!/bin/bash\nbash -c "${@: -1}"\n' > "$fake/ssh"; chmod +x "$fake/ssh"
restore() { PATH="$fake:$PATH" bash "$watchers" --restore; }
entry() { ls "$XDG_STATE_HOME"/nano-lrc-skills/watchers/*.watcher 2>/dev/null; }
# shellcheck disable=SC1090,SC2154  # the entry assigns pid
epid() { (set +u; source "$(entry)"; echo "$pid"); }
rm -f "$XDG_STATE_HOME"/nano-lrc-skills/watchers/*.watcher
nwin -n 2 -p big -l "$tmp/n.log" -i 0 -t 5 >/dev/null
check "normal end leaves no registry entry" "$(entry)" ""
printf 'echo never\n' > "$tmp/rq"
nwin -n 9 -p big -q "$tmp/rq" -l "$tmp/r.log" -i 30 -t 600 >/dev/null & wpid=$!
for _ in $(seq 25); do [[ -n $(entry) ]] && break; sleep 0.2; done
kill "$(epid)"; wait "$wpid" 2>/dev/null
check "watcher stopped with kill is forgotten" "$(restore | cut -d: -f1) $(entry)" "forgotten "
nwin -n 9 -p big -q "$tmp/rq" -l "$tmp/r.log" -i 30 -t 600 >/dev/null & wpid=$!
for _ in $(seq 25); do [[ -n $(entry) ]] && break; sleep 0.2; done
kill -9 "$(epid)"; wait "$wpid" 2>/dev/null
sed -i 's/^boot_id=.*/boot_id=before-reboot/; s/^started=.*/started='"$(( $(date +%s) - 100 ))"'/' "$(entry)"
out=$(restore)
check "watcher lost in a reboot is restored" "${out%%:*}" "restored"
newpid=$(epid)
check "restored watcher runs with the remaining timeout" "$(tr '\0' ' ' < "/proc/$newpid/cmdline" | grep -oE -- '-t [0-9]+' | awk '{print ($2 > 400 && $2 <= 500)}')" "1"
sed -i 's/^host=.*/host=other-login-node/' "$(entry)"
nwin -n 9 -p big -q "$tmp/rq" -l "$tmp/r.log" -i 30 -t 600 >/dev/null 2>&1; rc=$?
check "watcher alive on another login node blocks a second one" "$rc" "2"
printf '#!/bin/bash\nexit 255\n' > "$fake/ssh"
check "watcher on an unreachable login node is not restored" "$(restore | cut -d: -f1) $(epid)" "skipped $newpid"
printf '#!/bin/bash\nbash -c "${@: -1}"\n' > "$fake/ssh"
kill "$newpid"; for _ in $(seq 25); do kill -0 "$newpid" 2>/dev/null || break; sleep 0.2; done; rm -f "$(entry)"
# started through the lrc-node-window link, as agents do: still alive to restore and to a second watcher
ln -s "$window" "$tmp/lrc-node-window"
PATH="$fake:$PATH" "$tmp/lrc-node-window" -n 9 -p big -q "$tmp/rq" -l "$tmp/r.log" -i 30 -t 600 >/dev/null 2>&1 & wpid=$!
for _ in $(seq 25); do [[ -n $(entry) ]] && break; sleep 0.2; done
check "watcher started through the link is alive to restore" "$(restore | cut -d: -f1)" "alive"
nwin -n 9 -p big -q "$tmp/rq" -l "$tmp/r.log" -i 30 -t 600 >/dev/null 2>&1; rc=$?
check "and a second watcher on its log is refused" "$rc" "2"
kill "$(epid)"; wait "$wpid" 2>/dev/null; rm -f "$(entry)"

# partitions.sh
part() { PATH="$fake:$PATH" bash "$repo/skills/lrc-cluster/scripts/partitions.sh" "$@"; }
check "uncharged partitions with preferred account" "$(part | tr '\n' ' ')" "dirac1 dirac1 24 etna nano 24 etna_bigmem nano 32 etna_c40 nano 40 "
check "charged partition: smallest node, account QOS" "$(part -a -l lr6)" "lr6 ac_nanotheory 32 lr_normal yes"
part lr6 >/dev/null 2>&1; check "charged partition needs -a" "$?" "2"
check "comma list of partitions" "$(part etna,etna_c40 | tr '\n' ' ')" "etna nano 24 etna_c40 nano 40 "
part other >/dev/null 2>&1; check "partition without association rejected" "$?" "2"
printf 'LRC_DEFAULT_PARTITION=etna_c40\n' > "$tmp/user.conf"
out="$(LRC_CONFIG="$tmp/user.conf" submit "$camp/03_interface/03_br_pt111/r01/01_prepare")"
grep -qx -- "--partition=etna_c40" <<< "$out"; check "user config overrides site defaults" "$?" "0"
out="$(LRC_CONFIG="$tmp/user.conf" LRC_DEFAULT_PARTITION=dirac1 submit "$camp/03_interface/03_br_pt111/r01/01_prepare")"
grep -qx -- "--partition=dirac1" <<< "$out"; check "environment overrides user config" "$?" "0"

# templates take ranks from the allocation
for f in skills/lrc-cluster/assets/mpi_cpu.sbatch workflows/comodino-chains/assets/comodino_chain.sbatch; do
    grep -qE '^#SBATCH --ntasks=' "$repo/$f"; check "$f has no fixed --ntasks" "$?" "1"
    grep -q 'SLURM_CPUS_ON_NODE' "$repo/$f"; check "$f derives ranks from the allocation" "$?" "0"
done

# submit_chain.sh partition argument
out="$(submit "$camp/03_interface/03_br_pt111/r01/01_prepare" minimize etna_c40)"
grep -qx -- "--partition=etna_c40" <<< "$out"; check "chain partition" "$?" "0"
grep -qx -- "--ntasks-per-node=40" <<< "$out"; check "chain c40 whole node" "$?" "0"
out="$(submit "$camp/03_interface/03_br_pt111/r01/01_prepare")"
grep -qx -- "--ntasks-per-node=24" <<< "$out"; check "chain etna default whole node" "$?" "0"
out="$(EXCLUDE_NODES_FILE="$tmp/excluded.dat" submit "$camp/03_interface/03_br_pt111/r01/01_prepare" minimize etna)"
grep -qx -- "--exclude=n0001.etna0,n0068.etna0,n0214.etna0" <<< "$out"; check "chain exclude list" "$?" "0"

# install.sh
src="$tmp/share" home="$tmp/home"
mkdir -p "$src" "$home"
cp "$repo/install.sh" "$src/"
skill "$src" skills/lrc-one
skill "$src" workflows/flow-two
mkdir -p "$src/bin" && touch "$src/skills/lrc-one/tool.sh" && ln -s ../skills/lrc-one/tool.sh "$src/bin/lrc-one-tool"
chmod -R a-w "$src"
HOME="$home" "$src/install.sh" >/dev/null; check "install succeeds from read-only checkout" "$?" "0"
chmod -R u+w "$src"
for t in .claude/skills .agents/skills; do
    check "links lrc-one into $t" "$(readlink "$home/$t/lrc-one")" "$src/skills/lrc-one"
    check "links flow-two into $t" "$(readlink "$home/$t/flow-two")" "$src/workflows/flow-two"
done

check "links commands into ~/.local/bin" "$(readlink "$home/.local/bin/lrc-one-tool")" "$src/bin/lrc-one-tool"
HOME="$home" CLAUDE_CONFIG_DIR="$home/.claude-alt" "$src/install.sh" >/dev/null
check "links into CLAUDE_CONFIG_DIR/skills" "$(readlink "$home/.claude-alt/skills/lrc-one")" "$src/skills/lrc-one"
rm -rf "$home/.claude-alt"
HOME="$home" "$src/install.sh" --check >/dev/null; check "check clean after install" "$?" "0"
check "second run is silent" "$(HOME="$home" PATH="$home/.local/bin:$PATH" "$src/install.sh")" ""

mkdir -p "$home/.claude/skills/lrc-mine"
ln -s /elsewhere "$home/.agents/skills/lrc-mine"
skill "$src" skills/lrc-mine
out="$(HOME="$home" "$src/install.sh")"
grep -q "skip $home/.claude/skills/lrc-mine" <<< "$out"; check "own directory skipped" "$?" "0"
check "own directory untouched" "$(test -L "$home/.claude/skills/lrc-mine"; echo $?)" "1"
check "foreign link untouched" "$(readlink "$home/.agents/skills/lrc-mine")" "/elsewhere"
rm -rf "$src/skills/lrc-mine"

mv "$src/skills/lrc-one" "$src/workflows/lrc-one"
HOME="$home" "$src/install.sh" --check >/dev/null; check "check reports moved skill" "$?" "1"
HOME="$home" "$src/install.sh" >/dev/null
check "moved skill relinked" "$(readlink "$home/.claude/skills/lrc-one")" "$src/workflows/lrc-one"
rm -rf "$src/workflows/flow-two"
HOME="$home" "$src/install.sh" >/dev/null
check "deleted skill link removed" "$(test -L "$home/.agents/skills/flow-two"; echo $?)" "1"

HOME="$home" "$src/install.sh" --bogus >/dev/null 2>&1; check "unknown option rejected" "$?" "2"
check "unknown option installs nothing" "$(ls "$home/.claude/skills" | sort | tr '\n' ' ')" "lrc-mine lrc-one "
HOME="$home" "$src/install.sh" --uninstall >/dev/null; check "uninstall succeeds" "$?" "0"
check "uninstall removes own links" "$(test -L "$home/.claude/skills/lrc-one"; echo $?)$(test -L "$home/.local/bin/lrc-one-tool"; echo $?)" "11"
check "uninstall keeps own directory" "$(test -d "$home/.claude/skills/lrc-mine"; echo $?)" "0"
check "uninstall keeps foreign link" "$(readlink "$home/.agents/skills/lrc-mine")" "/elsewhere"

# lrc-watchers --session: silent without jobs or problems; lists recent problems, not routine events
sfake="$tmp/sessbin"; mkdir -p "$sfake"
printf '#!/bin/bash\n:\n' > "$sfake/ps"; printf '#!/bin/bash\n:\n' > "$sfake/squeue"
printf '#!/bin/bash\n[[ $1 == events ]] && cat "%s/events.txt"\n:\n' "$tmp" > "$sfake/mdwatch"
chmod +x "$sfake"/*; : > "$tmp/events.txt"
printf '#!/bin/bash\necho "${LINGER:-yes}"\n' > "$sfake/loginctl"; chmod +x "$sfake/loginctl"
sess() { PATH="$sfake:$PATH" XDG_CONFIG_HOME="$tmp/xdg-config" bash "$repo/skills/lrc-mdwatch/scripts/watchers.sh" --session; }
check "session summary silent with nothing to report" "$(sess)" ""
now=$(date -u +%FT%TZ)
printf '%s  FINISHED      job 1  ok\n%s  FAILED        job 2  bad\n2000-01-01T00:00:00Z  FAILED  job 3  old\n' "$now" "$now" > "$tmp/events.txt"
check "session summary lists recent problems only" "$(sess | grep -c 'job [123] ')" "1"
: > "$tmp/events.txt"
check "session summary flags linger off" "$(LINGER=no sess | grep -c 'linger is off.*lrc-resume')" "1"
printf '#!/bin/bash\ncat "%s/ps.txt"\n' "$tmp" > "$sfake/ps"
printf '%s\n' "  11  01:00 /bin/bash /x/bin/lrc-node-window -n 6 -l /x/w.log" "  12  01:00 bash /x/bin/mdwatch wait 5 --timeout 9" \
    "  13  00:07 opencode run Task: restore my mdwatch wait and node-window watcher" > "$tmp/ps.txt"
check "watcher list ignores an agent whose prompt names them" "$(PATH="$sfake:$PATH" bash "$repo/skills/lrc-mdwatch/scripts/watchers.sh" | sed -n '2,/^==/p' | awk '$1 ~ /^[0-9]+$/ {print $1}' | tr '\n' ' ')" "11 12 "

# excluded_nodes.sh
ex="$repo/skills/lrc-cluster/scripts/excluded_nodes.sh"
printf '# bad nodes, who and why\nn0001.etna0, n0068.etna0  # failed 2026-10-01\n\nn0214.etna0\n' > "$tmp/excl_comments"
check "excluded list drops comments and blanks" "$(EXCLUDE_NODES_FILE="$tmp/excl_comments" bash "$ex")" "n0001.etna0,n0068.etna0,n0214.etna0"
check "empty EXCLUDE_NODES_FILE excludes nothing" "$(EXCLUDE_NODES_FILE= bash "$ex")" ""
EXCLUDE_NODES_FILE="$tmp/nope" bash "$ex" >/dev/null 2>&1; check "unreadable excluded list rejected" "$?" "2"

# personal list adds to the group list; lrc-exclude edits it and updates pending jobs
check "personal list adds to the group list" "$(EXCLUDE_NODES_FILE="$tmp/excl_comments" LRC_PERSONAL_EXCLUDE_FILE="$tmp/mine" bash -c 'printf "n9.lr6\nn0214.etna0\n" > "$LRC_PERSONAL_EXCLUDE_FILE"; bash "$1"' _ "$ex")" "n0001.etna0,n0068.etna0,n0214.etna0,n9.lr6"
cat > "$fake/squeue" <<'SH'
#!/bin/bash
[[ "$*" == *" -j "* ]] && { [[ -n ${FAKE_PENDING:-} ]] && echo PENDING; exit 0; }
printf '%s\n' 501 502 502 503
SH
cat > "$fake/scontrol" <<'SH'
#!/bin/bash
case "$1 $2" in
    "show job") case ${@: -1} in 501) echo "JobId=501 ExcNodeList=${FAKE_EXC501:-n1.lr6} Partition=lr6" ;; 503) echo "JobId=503 ReqNodeList=n7.lr6 ExcNodeList=(null)" ;; *) echo "JobId=502 ExcNodeList=(null)" ;; esac ;;
    "show hostnames") echo "n7.lr6"; echo "n8.lr6" ;;
    update*) printf '%s\n' "$*" >> "$FAKE_LOG" ;;
esac
SH
cat > "$fake/sinfo.nodes" <<'SH'
#!/bin/bash
if [[ "$*" == *" -n "* ]]; then
    [[ "$*" == *bogus* ]] && exit 0
    n="$*"; n=${n#*-n }; n=${n%% *}
    case "$*" in *%N*) echo "$n" ;; *%t*) [[ $n == *busy* ]] && echo alloc || echo idle ;; *) echo etna ;; esac
    exit 0
fi
printf 'n1.etna0 idle\nn2.etna0 idle*\nn3.etna0 idle\n'
SH
chmod +x "$fake/squeue" "$fake/scontrol" "$fake/sinfo.nodes"
printf '# group list\nn3.etna0  # someone 2026-10, failed jobs\n' > "$tmp/shared"
exc() { PATH="$fake:$PATH" LRC_EXCLUDE_NODES_FILE="$tmp/shared" LRC_PERSONAL_EXCLUDE_FILE="$tmp/mine2" LRC_STATE_DIR="$tmp/xstate" \
    FAKE_LOG="$tmp/scontrol.log" bash "$repo/skills/lrc-nodes/scripts/exclude.sh" "$@"; }
check "add updates each pending job once, never one pinned to nodes" "$(exc add -m "slow in bench" -e "job:28643241" 'n0[7-8].lr6')" "$(printf 'updated 501\nupdated 502')"
check "add merges with the job's exclusion" "$(cat "$tmp/scontrol.log")" "$(printf 'update JobId=501 ExcNodeList=n1.lr6,n7.lr6,n8.lr6\nupdate JobId=502 ExcNodeList=n7.lr6,n8.lr6')"
check "entry records partition, dates, reason and evidence" "$(grep '^n7.lr6 ' "$tmp/mine2" | sed 's/  #.*recheck=[0-9-]*//')" 'n7.lr6 reason="slow in bench" evidence="job:28643241"'
grep -q "recheck=$(date -d '+30 days' +%F)" "$tmp/mine2"; check "recheck date defaults to 30 days" "$?" "0"
exc add -n -m again n7.lr6
check "re-adding replaces the entry" "$(grep -c '^n7.lr6 ' "$tmp/mine2")" "1"
exc add -s -m x n9.etna0 >/dev/null 2>&1; check "shared list needs LRC_EDIT_SHARED=1" "$?" "2"
out="$(exc list)"
check "legacy shared entry is due" "$(awk '$2 == "n3.etna0" {print $1, $7}' <<< "$out")" "shared due"
check "new personal entry is ok" "$(awk '$2 == "n8.lr6" {print $1, $7}' <<< "$out")" "personal ok"
out="$(exc list --tsv)"
check "list --tsv has 6 fields per entry, no header" "$(awk -F'\t' '{print NF}' <<< "$out" | sort -u) $(grep -c '^LAYER' <<< "$out")" "6 0"
check "list --tsv personal entry" "$(awk -F'\t' '$1 == "n8.lr6"' <<< "$out" | sed "s/$(date -d '+30 days' +%F)/RECHECK/")" "$(printf 'n8.lr6\tpersonal\tetna\tRECHECK\tok\tslow in bench')"
check "list --tsv shared legacy entry" "$(awk -F'\t' '$1 == "n3.etna0"' <<< "$out")" "$(printf 'n3.etna0\tshared\t-\t-\tdue\tsomeone 2026-10, failed jobs')"
exc remove -m "fixed by admins" n7.lr6
check "remove leaves jobs without the node alone" "$(wc -l < "$tmp/scontrol.log")" "2"
exc add -n -m x n9.lr6
check "remove releases the node from pending jobs, keeping listed ones" "$(FAKE_EXC501=n1.lr6,n9.lr6,n3.etna0,n8.lr6 exc remove -m ok n9.lr6; tail -n 1 "$tmp/scontrol.log")" "$(printf 'updated 501\nupdate JobId=501 ExcNodeList=n1.lr6,n3.etna0,n8.lr6')"
check "remove drops the entry and logs it" "$(grep -c '^n7.lr6 ' "$tmp/mine2") $(grep -c 'remove n7.lr6 .*fixed by admins' "$tmp/mine2.history")" "0 1"
check "PATH tools see the personal entries" "$(EXCLUDE_NODES_FILE= LRC_PERSONAL_EXCLUDE_FILE="$tmp/mine2" bash "$ex")" "n8.lr6"
# recheck: a due personal entry is benched against an idle node on no list, then housekeep removes it when healthy
sed -i 's/recheck=[0-9-]*/recheck=2020-01-01/' "$tmp/mine2"
check "recheck plans due entries with an idle reference" "$(exc recheck)" "would recheck personal n8.lr6 on etna against n1.etna0"
LRC_ALLOW_CHARGED=1 exc recheck -x >/dev/null
grep -q -- "--deadline=now+30minutes" "$tmp/xstate/rechecks.tsv"; check "recheck jobs carry a deadline" "$?" "0"
printf '#!/bin/bash\necho "$*" >> "%s"\n' "$tmp/scancel.log" > "$fake/scancel"; chmod +x "$fake/scancel"
check "pending recheck is cancelled" "$(FAKE_PENDING=1 exc housekeep | grep -c 'did not start') $(wc -l < "$tmp/scancel.log")" "1 1"
check "housekeep skips while another holds its lock" "$( (flock 7; exc housekeep) 7> "$tmp/xstate/housekeep.lock" | grep -c "another housekeep is running")" "1"
LRC_ALLOW_CHARGED=1 exc recheck -x >/dev/null
d=$(cut -f4 "$tmp/xstate/rechecks.tsv")
check "recheck submits once and records it" "$(wc -l < "$tmp/xstate/rechecks.tsv") $(exc recheck | wc -l)" "1 0"
printf 'NODEBENCH n8.lr6 etna 24 9800\nNODEBENCH n1.etna0 etna 24 10000\n' > "$d/nodebench-x.out"
exc housekeep >/dev/null
check "healthy recheck removes a personal entry" "$(grep -c '^n8.lr6 ' "$tmp/mine2") $(grep -c 'healthy recheck 98%' "$tmp/mine2.history")" "0 1"
LRC_RECHECK_SHARED=1 exc recheck -x >/dev/null
d=$(cut -f4 "$tmp/xstate/rechecks.tsv")
printf 'NODEBENCH n3.etna0 etna 24 9900\nNODEBENCH n1.etna0 etna 24 10000\n' > "$d/nodebench-x.out"
out="$(exc housekeep)"
grep -q "PROPOSE removing n3.etna0" <<< "$out"; check "healthy shared entry is only proposed" "$?$(grep -c '^n3.etna0' "$tmp/shared")" "01"
check "proposal shows in list" "$(exc list -d | awk '$2 == "n3.etna0" {print $7}')" "propose-remove"
exc add -n -m x n5.busy >/dev/null
sed -i 's/recheck=[0-9-]*/recheck=2020-01-01/' "$tmp/mine2"
check "busy node is not rechecked" "$(exc recheck | grep busy)" "skip n5.busy: not idle"
LRC_ALLOW_CHARGED=1 exc recheck -x -q n5.busy >/dev/null
check "queued recheck benches a busy node with the long deadline" "$(grep -c $'^n5.busy\t.*--deadline=now+2days.*\tqueued$' "$tmp/xstate/rechecks.tsv")" "1"
check "housekeep keeps a queued recheck pending" "$(FAKE_PENDING=1 exc housekeep | grep -c 'did not start') $(grep -c '^n5.busy' "$tmp/xstate/rechecks.tsv")" "0 1"
exc add -n -m x n1.bogus >/dev/null 2>&1; check "add refuses a node SLURM does not know" "$?$(grep -c bogus "$tmp/mine2")" "20"
exc add -n -m x n1.etna0 -d >/dev/null 2>&1; check "add refuses a stray option" "$?$(grep -c '^-' "$tmp/mine2")" "20"
exc list -x >/dev/null 2>&1; check "list refuses an unknown option" "$?" "2"
printf 'n1.lr6\n-d list\n' > "$tmp/badlist"
check "invalid tokens skipped with a warning" "$(EXCLUDE_NODES_FILE="$tmp/badlist" bash "$ex" 2>"$tmp/err") $(grep -c 'invalid node name' "$tmp/err")" "n1.lr6 2"
check "rechecked legacy entry keeps its reason and gets a date" "$(grep -c "^n3.etna0  # .*recheck=$(date -d '+30 days' +%F) reason=\"someone 2026-10, failed jobs\"" "$tmp/shared")" "1"
rm "$fake/scontrol" "$fake/sinfo.nodes"

# xbatch.sh
xb="$repo/skills/lrc-cluster/scripts/xbatch.sh"
out="$(PATH="$fake:$PATH" EXCLUDE_NODES_FILE="$tmp/excluded.dat" bash "$xb" -p etna job.sbatch)"
check "xbatch adds the exclude list first" "$out" "$(printf -- '--exclude=n0001.etna0,n0068.etna0,n0214.etna0\n--account=nano\n--qos=normal\n-p\netna\njob.sbatch')"
check "xbatch without a list is plain sbatch" "$(PATH="$fake:$PATH" bash "$xb" job.sbatch)" "job.sbatch"
check "xbatch fills account and QOS of -p" "$(PATH="$fake:$PATH" bash "$xb" --parsable -p etna_c40 job.sbatch -p x | tr '\n' ' ')" "--account=nano --qos=normal --parsable -p etna_c40 job.sbatch -p x "
PATH="$fake:$PATH" bash "$xb" -p lr6 job.sbatch >/dev/null 2>&1; check "xbatch refuses an unapproved charged partition" "$?" "2"
PATH="$fake:$PATH" EXCLUDE_NODES_FILE="$tmp/nope" bash "$xb" job.sbatch >/dev/null 2>&1; check "xbatch unreadable list rejected" "$?" "2"

# free_nodes.sh
cat > "$fake/sinfo.nodes" <<'SH'
#!/bin/bash
for a in "$@"; do [[ ${prev:-} == -p ]] && part=$a; prev=$a; done
case $part in
    etna) printf 'n1 idle (null) gpu:0\nn2 idle (null) gpu:0\nn3 idle* (null) gpu:0\nn4 alloc (null) gpu:0\nn5 drain (null) gpu:0\n' ;;
    etna_gpu) printf 'g1 idle gpu:V100:2 gpu:V100:0(IDX:N/A)\ng2 mix gpu:V100:2 gpu:V100:1(IDX:0)\ng3 drain* gpu:K80:4 gpu:K80:0(IDX:N/A)\n' ;;
esac
SH
printf '#!/bin/bash\n[[ "$*" == *etna_gpu* ]] || printf "1\\n2\\n"\n' > "$fake/squeue"
chmod +x "$fake/sinfo.nodes" "$fake/squeue"
fn="$repo/skills/lrc-nodes/scripts/free_nodes.sh"
check "free_nodes counts exact idle" "$(PATH="$fake:$PATH" bash "$fn" etna)" "etna idle=2 alloc=1 mixed=0 unavailable=2 total=5 pending_jobs=2"
printf 'n2\n' > "$tmp/excl1"
check "free_nodes drops excluded nodes" "$(PATH="$fake:$PATH" EXCLUDE_NODES_FILE="$tmp/excl1" bash "$fn" etna)" "etna idle=1 alloc=1 mixed=0 unavailable=3 total=5 pending_jobs=2"
check "free_nodes table" "$(PATH="$fake:$PATH" bash "$fn" -t etna | awk '{print $1, $2, $8}' | tr '\n' ' ')" "PARTITION IDLE FREE_GPUS etna 2  "
check "free_nodes free GPUs" "$(PATH="$fake:$PATH" bash "$fn" etna_gpu)" "etna_gpu idle=1 alloc=0 mixed=1 unavailable=1 total=3 pending_jobs=0 free_gpus=V100:3"

# pend_check.sh
pc="$tmp/pcbin"; mkdir -p "$pc"
cat > "$pc/sacctmgr" <<'SH'
#!/bin/bash
if [[ $* == *"show qos"* ]]; then echo "$*" >> "${PC_QOS_LOG:-/dev/null}"; echo "${PC_QOS:-|}"; exit 0; fi
exec "${0%/*}/../fakebin/sacctmgr" "$@"
SH
cat > "$pc/sinfo" <<'SH'
#!/bin/bash
[[ -n ${PC_SINFO_FAIL:-} && $* == *" -N "* ]] && exit 1
for a in "$@"; do [[ ${prev:-} == -p ]] && part=$a; prev=$a; done
case "$*" in
    *"%P %c"*) printf '%s\n' 'dirac1 24' 'etna* 24' 'etna_bigmem 32' 'etna_c40 40'; exit 0 ;;
    *"-o %G"*) [[ $part == etna_c40 ]] && echo gpu:V100:2 || echo '(null)'; exit 0 ;;
    *"-o %m"*) [[ $part == etna_bigmem ]] && echo 190000 || echo 95000; exit 0 ;;
    *"-o %f"*) echo "${PC_FEAT:-(null)}"; exit 0 ;;
    *"-t idle -o %N"*) [[ $part == etna ]] && echo e1,e2; exit 0 ;;
esac
case $part in
    dirac1) printf 'd1 down* x\nd2 drained x\nd3 alloc x\n' ;;
    etna) printf 'e1 idle x\ne2 idle x\ne3 alloc x\n' ;;
    etna_bigmem) printf 'b1 idle x\nb2 idle x\nb3 idle x\n' ;;
    etna_c40) printf 'c1 idle x\nc2 idle x\n' ;;
esac
SH
cat > "$pc/squeue" <<'SH'
#!/bin/bash
[[ "$*" == *--start* ]] && { echo "${PC_START:-N/A}"; exit 0; }
case "$*" in
    *"-j 1_2"*) printf 'RUNNING|dirac1|2|2-00:00:00|None\nPENDING|dirac1|2|2-00:00:00|Resources\n' ;;
    *"-j 1"*) echo 'PENDING|dirac1|2|2-00:00:00|Resources' ;;
    *"-j 2"*) echo 'PENDING|dirac1|4|2-00:00:00|Resources' ;;
    *"-j 3"*) echo 'RUNNING|dirac1|2|2-00:00:00|None' ;;
    *"-j 4"*) echo 'PENDING|dirac1|3|2-00:00:00|Priority' ;;
    *"-j 5"*) echo 'PENDING|dirac1|2|2-00:00:00|Dependency' ;;
    *"-j 6"*) echo 'PENDING|etna|2|3-00:00:00|Priority' ;;
    *"-j"*) exit 1 ;;
    *) seq 7 ;;
esac
SH
cat > "$pc/scontrol" <<'SH'
#!/bin/bash
[[ $1 == update ]] && { echo "$*" >> "${PC_UPD_LOG:-/dev/null}"; exit 0; }
[[ "$1 $2" == "show res" ]] && { echo "${PC_RES:-}"; exit 0; }
[[ "$1 $2" == "show hostnames" ]] && { tr ',' '\n' <<< "$3"; exit 0; }
[[ $2 == job ]] && { echo "JobId=$3 ${PC_EXTRA:-} NumNodes=2-2 NumCPUs=${PC_CPUS:-48} Features=(null) Reservation=(null)"; exit 0; }
case $3 in dirac1) echo 'MaxTime=UNLIMITED DefMemPerNode=256000' ;; etna_bigmem) echo 'MaxNodes=UNLIMITED MaxTime=3-00:00:00 MinNodes=0' ;; *) echo 'MaxTime=UNLIMITED' ;; esac
SH
chmod +x "$pc"/*
pk="$repo/skills/lrc-nodes/scripts/pend_check.sh"
pcheck() { PATH="$pc:$PATH" LRC_BIGMEM_PARTITIONS=etna_bigmem bash "$pk" "$@"; }
out="$(pcheck 1)"
check "pend_check counts the job's partition" "$(head -n 1 <<< "$out")" "dirac1: idle=0 alloc=1 mixed=0 unavailable=2 (down=1 drain=1) total=3 pending_jobs=7"
check "pend_check offers a regular partition with QOS and no bigmem or GPU one" "$(grep '^could start' <<< "$out")" "could start now on etna (idle=2): scontrol update JobId=1 Partition=etna Account=nano QOS=normal"
check "pend_check offers bigmem only when nothing else fits" "$(PC_CPUS=72 pcheck 4 | grep '^could start')" "could start now on etna_bigmem (bigmem) (idle=3): scontrol update JobId=4 Partition=etna_bigmem Account=nano QOS=normal"
check "pend_check skips partitions with fewer cores per node" "$(PC_CPUS=66 pcheck 1 | sed -n 2p)|$(PC_CPUS=66 pcheck 1 | grep -c '^could start')" "job 1: 2 nodes x 33 cpus, limit 2-00:00:00, reason Resources|0"
check "pend_check skips partitions with too little memory" "$(PC_EXTRA=MinMemoryNode=150G pcheck 1 | grep -o 'on [a-z_0-9]* (bigmem)')|$(PC_EXTRA=MinMemoryNode=300G pcheck 1 | tail -n 1)" "on etna_bigmem (bigmem)|no other partition can start it now"
check "pend_check ignores a memory request equal to the partition default" "$(PC_EXTRA=MinMemoryNode=250G pcheck 1 | grep -c 'could start now on etna ')" "1"
check "pend_check matches the GPU type" "$(PC_EXTRA=TresPerNode=gres/gpu:V100:1 pcheck 1 | grep -o 'on [a-z_0-9]* ')|$(PC_EXTRA=TresPerNode=gres/gpu:A100:1 pcheck 1 | tail -n 1)" "on etna_c40 |no other partition can start it now"
check "pend_check says a move will not help for a dependency" "$(pcheck 5 | tail -n 1)" "a move will not help: Dependency"
check "pend_check offers no move for a reservation" "$(PC_EXTRA=Reservation=maint pcheck 1 | tail -n 1)" "reserved: maint"
check "pend_check asks to check a constraint" "$(PC_EXTRA=Features=avx512 pcheck 1 | tail -n 1)" "check features: avx512"
check "pend_check takes the pending row of an array id" "$(pcheck 1_2 | sed -n 2p)" "job 1_2: 2 nodes x 24 cpus, limit 2-00:00:00, reason Resources"
check "pend_check reports counts unavailable when sinfo fails and exits 0" "$(PC_SINFO_FAIL=1 pcheck 1 | head -n 1)|$(PC_SINFO_FAIL=1 pcheck 1 >/dev/null 2>&1; echo $?)" "dirac1: counts unavailable (sinfo failed)|0"
check "pend_check skips a candidate whose QOS caps the nodes or the time" "$(PC_QOS='3-00:00:00|node=1' pcheck 1 | tail -n 1)|$(PC_QOS='1-00:00:00|' pcheck 1 | tail -n 1)|$(PC_QOS='3-00:00:00|cpu=48,node=2' pcheck 1 | grep -c '^could start')" "no other partition can start it now|no other partition can start it now|1"
: > "$tmp/qos.log"; PC_QOS_LOG="$tmp/qos.log" pcheck 1 >/dev/null
check "pend_check reads each QOS once" "$(wc -l < "$tmp/qos.log")" "1"
check "pend_check says when no partition fits" "$(pcheck 2 | tail -n 1)" "no other partition can start it now"
pcheck 3 >/dev/null 2>&1; check "pend_check refuses a running job" "$?" "2"
pcheck 9 >/dev/null 2>&1; check "pend_check refuses an unknown job" "$?" "2"
: > "$tmp/upd.log"
check "pend_check --move -n plans a move to the first listed partition that fits, changing nothing" "$(PC_UPD_LOG="$tmp/upd.log" pcheck --move -n 1 etna_c40:etna_bigmem:etna | tail -n 1)|$(wc -l < "$tmp/upd.log")" \
    "would move 1 from dirac1 to etna_bigmem (idle=3): scontrol update JobId=1 Partition=etna_bigmem Account=nano QOS=normal|0"
check "pend_check --move needs a margin of idle nodes" "$(LRC_MOVE_MARGIN=1 pcheck --move -n 1 etna | tail -n 1)|$(LRC_MOVE_MARGIN=0 pcheck --move -n 1 etna | tail -n 1 | cut -c1-32)" \
    "not moved: no listed partition can start it now|would move 1 from dirac1 to etna"
check "pend_check --move moves and clears a constraint and core minimum the target lacks" "$(PC_UPD_LOG="$tmp/upd.log" PC_EXTRA="Features=lr6_cas MinCPUsNode=40" pcheck --move 1 etna_bigmem | tail -n 1)|$(cat "$tmp/upd.log")" \
    "moved 1 from dirac1 to etna_bigmem (idle=3)|update JobId=1 Partition=etna_bigmem Account=nano QOS=normal Features= MinCPUsNode=1"
check "pend_check --move -t raises the time limit only where the target allows it" "$(LRC_MOVE_MARGIN=0 pcheck --move -n -t 10-00:00:00 1 etna | tail -n 1 | grep -o 'TimeLimit=.*')|$(pcheck --move -n -t 10-00:00:00 1 etna_bigmem | tail -n 1 | grep -c TimeLimit)" \
    "TimeLimit=10-00:00:00|0"
check "pend_check --move waits for a job estimated to start soon" "$(PC_START=$(date -d '+10 min' +%Y-%m-%dT%H:%M:%S) pcheck --move -n 1 etna_bigmem | tail -n 1 | cut -c1-39)" "not moved: estimated to start on dirac1"
check "pend_check --move never moves a job pinned to nodes" "$(PC_EXTRA=ReqNodeList=e1 pcheck --move -n 1 etna_bigmem | tail -n 1)" "not moved: pinned to e1"
check "pend_check --move never moves a dependency" "$(pcheck --move -n 5 etna_bigmem | tail -n 1)" "a move will not help: Dependency"

res="ReservationName=maint StartTime=$(date -d '+5 hours' +%Y-%m-%dT%H:%M:%S) EndTime=x Nodes=e1 NodeCnt=1"
check "pend_check names a reservation that blocks a job its partition could start" "$(PC_RES="$res" pcheck 6 | grep -c '^reservation maint at .* blocks this job: it would start now with --time <= 0-04:4[45]:00')" "1"
rm -f "$tmp/pc_upd.log"
PC_RES="$res" PC_UPD_LOG="$tmp/pc_upd.log" pcheck --move 6 etna_c40 > /dev/null
PC_RES="$res" PC_UPD_LOG="$tmp/pc_upd.log" PC_EXTRA="Comment=mdwatch:move=etna_c40,shrink=ok" pcheck --move 6 etna_c40 > /dev/null
check "pend_check --move shortens only a shrink=ok job blocked by a reservation" "$(grep -c 'TimeLimit=0-04:4[45]:00' "$tmp/pc_upd.log")" "1"

# jobs.sh
mkdir -p "$tmp/proj/a" "$tmp/projx"
cat > "$fake/squeue" <<SH
#!/bin/bash
printf '%s\n' "11|RUNNING|etna|1:00|n1|$tmp/proj" "12|PENDING|etna|0:00|(Dependency)|$tmp/proj/a" "13|RUNNING|etna|1:00|n2|$tmp/projx"
SH
chmod +x "$fake/squeue"
check "jobs under a folder only" "$(cd "$tmp/proj" && PATH="$fake:$PATH" bash "$repo/skills/lrc-cluster/scripts/jobs.sh" | tr '\n' ' ')" "11 RUNNING etna 1:00 n1 . 12 PENDING etna 0:00 (Dependency) a "

# node_bench.sh report
nb="$tmp/nb" && mkdir -p "$nb"
echo "NODEBENCH n0000.etna0 etna 24 10000.0" > "$nb/nodebench-a.out"
echo "NODEBENCH n0214.etna0 etna 24 7000.0" > "$nb/nodebench-b.out"
echo "NODEBENCH n0200.etna0 etna_bigmem 32 12700.0" > "$nb/nodebench-c.out"
check "node_bench report flags degraded node" "$(bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$nb")" "$(printf 'n0214.etna0 etna 24 7000.0 70 DEGRADED\nn0000.etna0 etna 24 10000.0 100\nn0200.etna0 etna_bigmem 32 12700.0 100')"

jn="$tmp/jnfake"; mkdir -p "$jn"
printf '#!/bin/bash\necho 2\n' > "$jn/squeue"
printf '#!/bin/bash\necho "n3 24.0 8000 0 0 2500 900 56 3 0"\necho "n2 24.1 0 0 0 2500 200000 56 0 0"\necho "n1 24.5 7000 140 0 2500 100 56 0 0"\necho "n4 24.0 0 5 0 799 900 56 0 0"\necho "n5 24.0 0 0 0 2500 900 40 9 4"\n' > "$jn/srun"
chmod +x "$jn/squeue" "$jn/srun"
check "job_nodes flags heavy swapping, slow clocks and IB faults, not light swap" "$(PATH="$jn:$PATH" bash "$repo/skills/lrc-nodes/scripts/job_nodes.sh" 42)" "$(printf 'n1 24.5 7000 140 0 2500 100 56 0 0 SWAP SWAPPING\nn2 24.1 0 0 0 2500 200000 56 0 0\nn3 24.0 8000 0 0 2500 900 56 3 0 SWAP\nn4 24.0 0 5 0 799 900 56 0 0 SLOW_CLOCK\nn5 24.0 0 0 0 2500 900 40 9 4 IB_RATE IB_ERRORS\nsuggest: lrc-exclude add -m "slow job 42" -e "SWAPPING si=140 so=0" n1\nsuggest: lrc-exclude add -m "slow job 42" -e "SLOW_CLOCK 799MHz (median 2500)" n4\nsuggest: lrc-exclude add -m "slow job 42" -e "IB_RATE 40Gb/s (best 56) IB_ERRORS +4 in 5 s" n5')"
check "job_nodes -s prints only the suspects" "$(PATH="$jn:$PATH" bash "$repo/skills/lrc-nodes/scripts/job_nodes.sh" -s 42)" "$(printf 'n1 SWAPPING si=140 so=0\nn4 SLOW_CLOCK 799MHz (median 2500)\nn5 IB_RATE 40Gb/s (best 56) IB_ERRORS +4 in 5 s')"
jb="$tmp/jbfake"; mkdir -p "$jb"; cp "$jn/squeue" "$jb/"
printf '#!/bin/bash\necho "n1 24.0 0 0 0 2095 900 56 0 0 2100"\necho "n2 24.0 0 0 0 2098 900 56 0 0 2100"\necho "n3 24.0 0 0 0 2600 900 56 0 0 2100"\n' > "$jb/srun"; chmod +x "$jb/srun"
check "job_nodes notes nodes at the base clock but does not name them as suspects" "$(PATH="$jb:$PATH" bash "$repo/skills/lrc-nodes/scripts/job_nodes.sh" 42 | grep -c BASE_CLOCK)|$(PATH="$jb:$PATH" bash "$repo/skills/lrc-nodes/scripts/job_nodes.sh" -s 42)" "2|"
check "node_bench report explains an empty folder" "$(bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$tmp" 2>&1 >/dev/null | grep -c "no benchmark results")" "1"
bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" submit etna >/dev/null 2>&1; check "node_bench submit needs two nodes" "$?" "2"
nbf="$tmp/nbfake" && mkdir -p "$nbf" && cp "$fake/sacctmgr" "$fake/sinfo" "$nbf/"
printf '#!/bin/bash\n[[ "$*" == *"-n n0214"* ]] && echo etna_bigmem || echo "etna*"\n' > "$nbf/sinfo.nodes"
printf '#!/bin/bash\n[[ "$*" == *"-w n0068 "* ]] && { echo "sbatch: error: Requested node configuration is not available" >&2; exit 1; }\nfor a; do [[ $a == -p ]] && p=1 && continue; [[ ${p:-} == 1 ]] && echo "job-$a" && p=; done\n' > "$nbf/sbatch"
chmod +x "$nbf/sinfo.nodes" "$nbf/sbatch"
out=$(cd "$tmp" && PATH="$nbf:$PATH" bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" submit etna n0068,n0214 n0013 "$tmp/nbs" 2>"$tmp/nbs.err"); rc=$?
check "node_bench submit benches each node in its own partition and goes on past a failed submission" \
    "$(echo $out) rc=$rc $(grep -c 'n0068: sbatch failed: sbatch: error: Requested node' "$tmp/nbs.err") $(grep -c 'n0214 is in etna_bigmem, not etna' "$tmp/nbs.err")" \
    "job-etna_bigmem job-etna rc=1 1 1"
pb="$tmp/pb" && mkdir -p "$pb"
printf 'NODEPAIR a,b etna 48 9000\nNODEPAIR a,c etna 48 9200\nNODEPAIR b,c etna 48 9100\nNODEPAIR a,d etna 48 900\nNODEPAIR b,d etna 48 950\nNODEPAIR c,d etna 48 1000\n' > "$pb/nodebench-pair-1.out"
printf 'NODEPAIR a,b etna 48 10000\nNODEPAIR a,c etna 48 10100\nNODEPAIR b,c etna 48 9900\nNODEPAIR a,e etna 48 8000\nNODEPAIR b,e etna 48 8100\nNODEPAIR c,e etna 48 7900\n' > "$tmp/pb2.out"
mkdir -p "$tmp/pb2" && mv "$tmp/pb2.out" "$tmp/pb2/nodebench-pair-1.out"
printf 'NODEPAIR a,b etna 48 9000\nNODEPAIR a,c etna 48 9100\nNODEPAIR b,c etna 48 9050\nNODEPAIR a,f etna 48 failed\nNODEPAIR b,f etna 48 failed\nNODEPAIR c,f etna 48 8900\n' > "$tmp/pb3.out"
mkdir -p "$tmp/pb3" && mv "$tmp/pb3.out" "$tmp/pb3/nodebench-pair-1.out"
check "node_bench pairs report flags a node in two failed pairs" "$(bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$tmp/pb3" | grep -E '^pairs: (f|a) ')" \
    "$(printf 'pairs: f 1 8900.0 98 FAILED_PAIRS failed=2\npairs: a 2 9050.0 100 failed=1')"
check "node_bench pairs report flags a node 20% slow, and LRC_BENCH_SLOW_PAIRS_PCT moves the cut" "$(bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$tmp/pb2" | head -n 1)|$(LRC_BENCH_SLOW_PAIRS_PCT=25 bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$tmp/pb2" | head -n 1)" \
    "pairs: e 3 8000.0 80 SLOW_PAIRS|pairs: e 3 8000.0 80"
check "node_bench pairs report singles out the node every slow pair shares" "$(bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$pb")" "$(printf 'pairs: d 3 950.0 10 SLOW_PAIRS\npairs: a 3 9000.0 99\npairs: b 3 9000.0 99\npairs: c 3 9100.0 100')"
mfake="$tmp/mfake" && mkdir -p "$mfake"
printf '#!/bin/bash\n[[ $2 == --json ]] && { echo "{\\"suspects\\": [{\\"node\\": \\"a\\"}, {\\"node\\": \\"d\\"}, {\\"node\\": \\"z\\"}]}"; exit 0; }\necho "$*" >> "%s/mclear.log"\n' "$tmp" > "$mfake/mdwatch" && chmod +x "$mfake/mdwatch"
cl=$(PATH="$mfake:$PATH" bash "$repo/skills/lrc-nodes/scripts/node_bench.sh" report "$pb" --clear | tail -n 1)
check "node_bench report --clear ends with a count" "$cl" "mdwatch: cleared 1 of 2 benched suspects (3 suspects in all)"
check "node_bench report --clear clears only unflagged benched suspects in mdwatch" "$(cat "$tmp/mclear.log")" "nodes clear a --by bench -m lrc-node-bench $(readlink -f "$pb"): 99% of best in pairs"

# lammps_perf.sh
cat > "$tmp/log.lammps" <<'LOG'
Loop time of 48.9 on 24 procs for 10000 steps with 6074 atoms
Performance: 8.835 ns/day, 2.716 hours/ns, 204.499 timesteps/s, 1.242 Matom-step/s
LOG
check "lammps_perf parses a log" "$(bash "$repo/skills/lrc-lammps/scripts/lammps_perf.sh" "$tmp/log.lammps")" "$tmp/log.lammps 24 10000 48.9 204.499 8.835"
echo "no run" > "$tmp/empty.log"
bash "$repo/skills/lrc-lammps/scripts/lammps_perf.sh" "$tmp/empty.log" >/dev/null 2>&1; check "lammps_perf reports logs without a run" "$?" "1"

# berkelium bk.sh (fake curl answering the MCP handshake and echoing the tool call)
bk="$repo/skills/berkelium/scripts/bk.sh"
cat > "$fake/curl" <<'SH'
#!/bin/bash
args="$*"
if [[ "$args" == *" -D "* ]]; then printf 'Mcp-Session-Id: s1\r\n'; exit 0; fi
[[ "$args" == *tools/call* ]] || exit 0
[[ "$args" == *"Mcp-Session-Id: s1"* ]] || { echo 'data: {"error":{"message":"no session"}}'; exit 0; }
tool="$(grep -oE '"name":"[a-z_]+"' <<< "$args" | head -1 | cut -d'"' -f4)"
printf 'data: {"result":{"content":[{"type":"text","text":"called %s"}]}}\n' "$tool"
SH
chmod +x "$fake/curl"
check "bk.sh rules calls the rules tool" "$(PATH="$fake:$PATH" bash "$bk" rules)" "called get_cluster_rules_and_specs"
printf 'kind: Pod\n' > "$tmp/pod.yaml"
check "bk.sh validate sends the manifest" "$(PATH="$fake:$PATH" bash "$bk" validate "$tmp/pod.yaml")" "called validate_manifest"
check "bk.sh validate reads stdin" "$(PATH="$fake:$PATH" bash "$bk" validate - < "$tmp/pod.yaml")" "called validate_manifest"
check "bk.sh ping" "$(PATH="$fake:$PATH" BK_MCP_URL=https://x.invalid/mcp bash "$bk" ping)" "ok https://x.invalid/mcp"
bash "$bk" validate >/dev/null 2>&1; check "bk.sh validate needs a file" "$?" "2"
bash "$bk" bogus >/dev/null 2>&1; check "bk.sh unknown command rejected" "$?" "2"
rm "$fake/curl"

# lrc-resubmit: pending 11 <- 12 <- 13 chain, 20 waits on 12 with afterok
rfake="$tmp/rfake" && mkdir -p "$rfake" "$tmp/rwd" && export RLOG="$tmp/rlog"
cat > "$rfake/squeue" <<'SH'
#!/bin/bash
declare -A dep=([11]="" [12]="afterany:11(unfulfilled)" [13]="afterany:12(unfulfilled)")
if [[ $* == *--me* ]]; then printf '%s\n' "11 (null)" "12 ${dep[12]}" "13 ${dep[13]}" "20 afterok:12(unfulfilled),afterany:9(unfulfilled)"; exit; fi
a="$*"; j=${a#*-j }; j=${j%% *}
case $* in *'%T %r'*) echo "PENDING ${FAKE_REASON:-Dependency}" ;; *%K*) echo N/A ;; *%E*) echo "${dep[$j]:-(null)}" ;; *%T*) echo PENDING ;; esac
SH
cat > "$rfake/sacct" <<SH
#!/bin/bash
echo "sbatch --parsable -p lr6 -N 2 -d afterany:9 --comment=mdwatch:stall=90 run.sbatch|$tmp/rwd"
SH
cat > "$rfake/sbatch" <<'SH'
#!/bin/bash
n=$(( $(grep -c ^sbatch "$RLOG" 2>/dev/null) + 1 ))
echo "sbatch $PWD $*" >> "$RLOG"
[[ $n == "${FAKE_FAIL:-}" ]] && exit 1
echo "$(( 100 + n ));cluster"
SH
printf '#!/bin/bash\necho "$(basename "$0") $*" >> "$RLOG"\n' > "$rfake/scontrol"
cp "$rfake/scontrol" "$rfake/scancel"
chmod +x "$rfake"/*
rsub() { PATH="$rfake:$PATH" "$repo/bin/lrc-resubmit" "$@"; }
check "resubmit dry run changes nothing" "$(rsub -n 11-13 >/dev/null; cat "$RLOG" 2>/dev/null)" ""
out=$(rsub -r chain.jobs 11-13)
check "resubmit maps old to new jobs" "$(head -3 <<< "$out" | tr '\n' ' ')" "11 101 12 102 13 103 "
check "resubmit chains the new jobs and keeps options" "$(grep ^sbatch "$RLOG" | sed -n 2p)" "sbatch $tmp/rwd --parsable --dependency=afterany:101 -p lr6 -N 2 --comment=mdwatch:stall=90 run.sbatch"
check "resubmit repoints other dependents" "$(grep -c 'scontrol update JobId=20 Dependency=afterok:102,afterany:9' "$RLOG")" "1"
check "resubmit appends new ids to the record file" "$(cut -d' ' -f1-2 "$tmp/rwd/chain.jobs" | tr '\n' ' ')" "101 resubmitted_from=11 102 resubmitted_from=12 103 resubmitted_from=13 "
check "resubmit holds first and cancels last" "$(sed -n '1p;$p' "$RLOG" | cut -d' ' -f1-2 | tr '\n' ' ')" "scontrol hold scancel 11 "
rm "$RLOG"
FAKE_FAIL=2 rsub 11-13 >/dev/null 2>&1; check "resubmit failure exits 1" "$?" "1"
check "resubmit failure cancels the new jobs and releases the old" "$(grep -E '^(scancel|scontrol release)' "$RLOG" | tr '\n' ' ')" "scancel 101 scontrol release 11 scontrol release 12 scontrol release 13 "
rm "$RLOG"; unset RLOG

# install.sh --personal
phome="$tmp/phome" && mkdir -p "$phome"
HOME="$phome" USER=jdoe "$repo/install.sh" --personal >/dev/null
check "personal skill named after the user" "$(sed -n 2p "$phome/.agents/skills/jdoe-lrc/SKILL.md")" "name: jdoe-lrc"
check "personal skill linked for Claude Code" "$(readlink "$phome/.claude/skills/jdoe-lrc")" "$phome/.agents/skills/jdoe-lrc"
echo edited >> "$phome/.agents/skills/jdoe-lrc/SKILL.md"
HOME="$phome" USER=jdoe "$repo/install.sh" --personal >/dev/null
check "personal skill never overwritten" "$(tail -n1 "$phome/.agents/skills/jdoe-lrc/SKILL.md")" "edited"

echo "$((total - failures))/$total passed"
exit $((failures > 0))
