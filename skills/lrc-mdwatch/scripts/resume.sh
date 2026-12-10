#!/bin/bash
# Recover your Lawrencium automation on this login node after a reboot or a move to another login node: turn
# linger back on (login nodes keep it on a tmpfs root, so a reboot loses it), start every enabled systemd user
# timer that is not running (mdwatch, lrc-exclude-housekeep, ...), and restart registered lrc-node-window
# watchers that died (lrc-watchers --restore).
# usage: lrc-resume [--check] [-q]
#   --check  report what would be done and change nothing (exit 1 if anything would)
#   -q       print only what was done or is wrong; for a login shell profile, e.g.
#            [[ $- == *i* && $(hostname) == *.scs00 ]] && lrc-resume -q
set -uo pipefail
[[ ${1:-} == -h || ${1:-} == --help ]] && { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 0; }
check="" quiet=""
for a in "$@"; do
    case $a in --check) check=1 ;; -q) quiet=1 ;; *) sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0" >&2; exit 2 ;; esac
done
here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
host=$(hostname -s) pending=0
say() { echo "lrc-resume ($host): $1"; }

if command -v loginctl > /dev/null; then
    if [[ $(loginctl show-user "$USER" -p Linger --value 2>/dev/null) == no ]]; then
        pending=1
        if [[ $check ]]; then say "would enable linger"
        elif loginctl enable-linger "$USER" 2>/dev/null; then say "enabled linger"
        else say "could not enable linger (loginctl enable-linger failed)"; fi
    elif [[ -z $quiet ]]; then say "linger already on"; fi
fi

if systemctl --user show-environment > /dev/null 2>&1; then
    [[ $check ]] || systemctl --user daemon-reload 2>/dev/null
    for t in "${XDG_CONFIG_HOME:-$HOME/.config}"/systemd/user/timers.target.wants/*.timer; do
        [[ -e $t ]] || continue
        unit=${t##*/}
        if systemctl --user is-active --quiet "$unit"; then
            [[ $quiet ]] || say "$unit running"
            continue
        fi
        pending=1
        if [[ $check ]]; then say "would start $unit"
        elif systemctl --user start "$unit"; then say "started $unit"
        else say "could not start $unit"; fi
    done
else
    say "no systemd user manager here (not a login session?); timers not checked"
fi

if [[ $check ]]; then
    out=$("$here/watchers.sh" --restore --dry-run)
    grep -q '^would restore' <<< "$out" && pending=1
else
    out=$("$here/watchers.sh" --restore)
fi
[[ $quiet ]] && out=$(grep -E '^(restored|would restore|failed|cannot)' <<< "$out" || true)
[[ -n $out ]] && sed "s/^/lrc-resume ($host): /" <<< "$out"
[[ $check ]] && exit $pending
exit 0
