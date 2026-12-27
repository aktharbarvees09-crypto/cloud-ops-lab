#!/usr/bin/env bash
# snapshot.sh - take an LVM snapshot before a risky change, then roll back to it or remove it.
#   sudo ./snapshot.sh create datavg/logs 64M     # copy-on-write snapshot datavg/logs_pre
#   sudo ./snapshot.sh status datavg/logs         # how full the snapshot is (it is lost at 100%)
#   sudo ./snapshot.sh rollback datavg/logs       # put the volume back as it was (unmounts it briefly)
#   sudo ./snapshot.sh remove datavg/logs         # the change worked: drop the snapshot
# Exit codes: 0 done, 1 snapshot over 80% full, 2 failed, 3 usage error.
set -euo pipefail

action=${1:-} lv=${2:-} size=${3:-}
[[ $action =~ ^(create|status|rollback|remove)$ ]] && [[ $lv == */* ]] || { sed -n '2,7p' "$0"; exit 3; }
[ "$(id -u)" -eq 0 ] || { echo "UNKNOWN - run as root"; exit 3; }
fail() { echo "FAILED - $*"; exit 2; }
vg=${lv%%/*} name=${lv#*/}
snap="$vg/${name}_pre"
lvs "$lv" > /dev/null 2>&1 || fail "logical volume $lv not found"
has_snap() { lvs "$snap" > /dev/null 2>&1; }

case $action in
  create)
    [[ $size =~ ^[0-9]+[MG]$ ]] || { echo "UNKNOWN - give the snapshot size, for example 64M"; exit 3; }
    has_snap && fail "$snap already exists: roll back or remove it first"
    lvcreate -q -s -L "$size" -n "${name}_pre" "$lv" > /dev/null   # XFS and ext4 are frozen for a moment, so it is consistent
    echo "OK - snapshot $snap created ($size for changed blocks)"
    ;;
  status)
    has_snap || { echo "OK - no snapshot of $lv"; exit 0; }
    read -r attr pct < <(lvs --noheadings -o lv_attr,snap_percent "$snap")
    [ "${attr:4:1}" = "I" ] && fail "$snap is invalid (it filled up): it can no longer be used to roll back"
    pct=${pct%.*}
    if [ "${pct:-0}" -ge 80 ]; then echo "WARNING - $snap is ${pct}% full: grow it (lvextend -L +64M $snap) or finish the change"; exit 1; fi
    echo "OK - $snap is ${pct:-0}% full"
    ;;
  rollback)
    has_snap || fail "no snapshot $snap to roll back to"
    mnt=$(findmnt -n -o TARGET "/dev/$lv" || true)
    if [ -n "$mnt" ]; then umount "$mnt" || fail "$mnt is busy: stop what uses it (see: fuser -vm $mnt)"; fi
    lvconvert -q --merge "$snap" > /dev/null   # waits until the old blocks are copied back
    if [ -n "$mnt" ]; then mount "/dev/$lv" "$mnt"; fi
    echo "OK - $lv rolled back to the snapshot${mnt:+ and mounted again at $mnt}"
    ;;
  remove)
    has_snap || { echo "OK - no snapshot of $lv"; exit 0; }
    lvremove -q -y "$snap" > /dev/null
    echo "OK - snapshot $snap removed"
    ;;
esac
