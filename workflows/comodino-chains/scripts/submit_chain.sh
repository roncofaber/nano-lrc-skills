#!/bin/bash
# Submit one comodino chain job with a short job name derived from the bundle path.
# Run from CAMPAIGN/99_jobs:
# usage: comodino-submit-chain BUNDLE [START_STAGE [PARTITION]] [extra sbatch options...]
# PARTITION (default LRC_DEFAULT_PARTITION) is any uncharged partition of lrc-partitions, which also gives
# the account, QOS and cores; the job takes every core of its node. A charged partition needs LRC_ALLOW_CHARGED=1.
# Excluded nodes are skipped. The env's bin/ comes from ENV_BIN or COMODINO_ENV_BIN (your config), the engine from
# MODULE or LRC_LAMMPS_MODULE.
# BUNDLE is CAMPAIGN/FAMILY/NN_system/rNN/NN_bundle, or a walker-start branch
# CAMPAIGN/FAMILY/NN_system/rNN/NN_walker_starts/wNN. The job name is
#   <campaign NN><family b|i>-<system>-<bundle initial><bundle NN | wNN>[r<replica>]
# with underscores dropped and "pair(s)" shortened to "p", e.g. 06i-brpt111-p01 for
# 06_kbr_pt111_f/03_interface/03_br_pt111/r01/01_prepare, 05b-nacl40p-o02 for a 40-pair observation or 06i-brpt111-w07
# for branch w07, with the replica suffix only when it is not r01. RECORDS, CODE (99_jobs/comodino) and the mdwatch
# comment follow from BUNDLE. Each branch is its own single-node job.
set -euo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
BUNDLE=$(readlink -f "${1:?usage: comodino-submit-chain BUNDLE [START_STAGE] [sbatch options]}")
START_STAGE=${2:-minimize}
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "$here/../../../lib/lrc.sh"
PARTITION=${3:-$LRC_DEFAULT_PARTITION}
shift $(( $# >= 3 ? 3 : $# ))
template=$here/../assets/comodino_chain.sbatch
read -r _ account cores qos _ < <(lrc_partition "$PARTITION") || exit 2
nodes=$(lrc_excluded_nodes) || exit 2
exclude=()
[[ -n "$nodes" ]] && exclude=(--exclude="$nodes")
ENV_BIN=${ENV_BIN:-${COMODINO_ENV_BIN:-}}
[[ -n $ENV_BIN ]] || lrc_die "set COMODINO_ENV_BIN (the env's bin/) in ~/.config/nano-lrc-skills/config, or ENV_BIN"
MODULE=${MODULE:-$LRC_LAMMPS_MODULE}

branch=""
if [[ $(basename "$BUNDLE") =~ ^w[0-9]{2}$ && $(basename "$(dirname "$BUNDLE")") == *_walker_starts ]]; then
    branch=$(basename "$BUNDLE")
    BUNDLE_ROOT=$(dirname "$BUNDLE")
else
    BUNDLE_ROOT=$BUNDLE
fi
bundle_name=$(basename "$BUNDLE_ROOT")
replica_dir=$(dirname "$BUNDLE_ROOT")
system_dir=$(dirname "$replica_dir")
family_dir=$(dirname "$system_dir")
campaign_dir=$(dirname "$family_dir")
[[ $(basename "$replica_dir") =~ ^r[0-9]{2}$ ]] || { echo "not a CAMPAIGN/FAMILY/NN_system/rNN/NN_bundle path: $BUNDLE" >&2; exit 2; }

case $(basename "$family_dir") in
    02_bulk) family=b ;;
    03_interface) family=i ;;
    *) echo "unknown family $(basename "$family_dir")" >&2; exit 2 ;;
esac
campaign_nn=$(basename "$campaign_dir" | grep -oE '^[0-9]+' || true)
system=$(basename "$system_dir" | sed -E 's/^[0-9]+_//; s/pairs?$/p/; s/_//g')
bundle=${branch:-$(sed -E 's/^([0-9]+)_(.).*/\2\1/' <<< "$bundle_name")}
replica=$(basename "$replica_dir")
name="${campaign_nn}${family}-${system}-${bundle}"
[[ $replica == r01 ]] || name+="${replica}"

RECORDS="$replica_dir/records/$bundle_name${branch:+/$branch}"
CODE="$campaign_dir/99_jobs/comodino"
exec sbatch --job-name="$name" --partition="$PARTITION" --account="$account" --qos="$qos" --ntasks-per-node="$cores" \
    ${exclude[@]+"${exclude[@]}"} --comment="mdwatch:stall=30,watch=$BUNDLE" \
    --export="ALL,BUNDLE=$BUNDLE,RECORDS=$RECORDS,START_STAGE=$START_STAGE,CODE=$CODE,ENV_BIN=$ENV_BIN,MODULE=$MODULE" \
    "$@" "$template"
