#!/bin/bash
# Submit one stage of a shared-walker suite as one job, one walker per node, every core of the node used.
# Run from CAMPAIGN/99_jobs:
# usage: comodino-submit-suite SUITE STAGE [PARTITION] [extra sbatch options...]
# SUITE is CAMPAIGN/FAMILY/NN_system/rNN/NN_metadynamics, STAGE one of wall_ramp, wall_relax, metadynamics, or a
# comma-separated list run in order in the same allocation (e.g. wall_ramp,wall_relax,metadynamics): the job stops at
# the first stage whose walker reviews do not all pass, and the nodes are not given back between stages. PARTITION
# (default LRC_DEFAULT_PARTITION) is any uncharged partition of lrc-partitions (lrc-cluster: account, QOS, cores); each
# walker gets every core of its node. A charged partition needs LRC_ALLOW_CHARGED=1. Stages may run on different
# partitions (comodino records the rank change). Excluded nodes are skipped. ENV_BIN or COMODINO_ENV_BIN gives the
# env's bin/, MODULE or LRC_LAMMPS_MODULE the engine. The job name is
# <campaign NN><b|i>-<system>-<stage initials>, e.g. 01i-naau111-m or 01i-naau111-wwm; CODE is CAMPAIGN/99_jobs/comodino.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
SUITE=$(readlink -f "${1:?usage: comodino-submit-suite SUITE STAGE [PARTITION] [sbatch options]}")
STAGE=${2:?usage: comodino-submit-suite SUITE STAGE [PARTITION] [sbatch options]}
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$here/../../../lib/lrc.sh"
PARTITION=${3:-$LRC_DEFAULT_PARTITION}
shift $(( $# >= 3 ? 3 : 2 ))

initials=""
for stage in ${STAGE//,/ }; do
    case "$stage" in wall_ramp|wall_relax|metadynamics) initials+=${stage:0:1} ;; *) echo "unknown stage $stage" >&2; exit 2 ;; esac
done
template=$here/../assets/suite_stage.sbatch
read -r _ account cores qos _ < <(lrc_partition "$PARTITION") || exit 2
nodes=$(lrc_excluded_nodes) || exit 2
exclude=()
[[ -n "$nodes" ]] && exclude=(--exclude="$nodes")
ENV_BIN=${ENV_BIN:-${COMODINO_ENV_BIN:-}}
[[ -n $ENV_BIN ]] || lrc_die "set COMODINO_ENV_BIN (the env's bin/) in ~/.config/nano-lrc-skills/config, or ENV_BIN"
MODULE=${MODULE:-$LRC_LAMMPS_MODULE}
[[ -f "$SUITE/suite.json" ]] || { echo "not a suite: $SUITE" >&2; exit 2; }
walkers=$(python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get("launch") == "lammps_partition", "suite predates partitioned launch; regenerate with protocol schema 2"; print(len(s["walkers"]))' "$SUITE/suite.json")

replica_dir=$(dirname "$SUITE")
system_dir=$(dirname "$replica_dir")
family_dir=$(dirname "$system_dir")
campaign_dir=$(dirname "$family_dir")
case $(basename "$family_dir") in
    02_bulk) family=b ;;
    03_interface) family=i ;;
    *) echo "unknown family $(basename "$family_dir")" >&2; exit 2 ;;
esac
campaign_nn=$(basename "$campaign_dir" | grep -oE '^[0-9]+' || true)
system=$(basename "$system_dir" | sed -E 's/^[0-9]+_//; s/pairs?$/p/; s/_//g')
name="${campaign_nn}${family}-${system}-${initials}"
[[ $(basename "$replica_dir") == r01 ]] || name+="$(basename "$replica_dir")"

exec sbatch --job-name="$name" --partition="$PARTITION" --account="$account" --qos="$qos" --nodes="$walkers" \
    --ntasks-per-node="$cores" ${exclude[@]+"${exclude[@]}"} \
    --comment="mdwatch:stall=30,watch=$SUITE" \
    --export="ALL,SUITE=$SUITE,STAGE=$STAGE,CODE=$campaign_dir/99_jobs/comodino,ENV_BIN=$ENV_BIN,MODULE=$MODULE" \
    "$@" "$template"
