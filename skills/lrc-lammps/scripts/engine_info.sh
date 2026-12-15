#!/bin/bash
# Provenance of a LAMMPS module: loads it and prints the resolved executable and its sha256, for run records and
# CoMoDInO authorizations. Refuses the broken pre-update3 and lammps/old builds. For a per-CPU-level module (an
# lmp-target next to lmp) it reports the binary chosen for the node it runs on.
# usage: lrc-lammps-engine [MODULE]   (default LRC_LAMMPS_MODULE, etc/site.conf)
# Output: module=MODULE executable=PATH sha256=HASH
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/lrc.sh"
module=${1:-$LRC_LAMMPS_MODULE}
case $module in
    lammps/20250722-gcc|lammps/20250722-gpu|lammps/20250722-intel|lammps/old/*)
        echo "engine_info: refusing $module (crashes in minimize with fix shake output_every=0)" >&2; exit 2 ;;
esac
type -t module >/dev/null || source /etc/profile.d/modules.sh
module load "$module"
exe=$(readlink -f "${LMP_EXEC:?$module did not set LMP_EXEC}")
[[ -x $(dirname "$exe")/lmp-target ]] && exe=$(readlink -f "$("$(dirname "$exe")/lmp-target")")
echo "module=$module executable=$exe sha256=$(sha256sum "$exe" | cut -d' ' -f1)"
