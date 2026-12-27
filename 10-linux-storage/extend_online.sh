#!/usr/bin/env bash
# extend_online.sh - grow a logical volume and its filesystem while it stays mounted and in use.
#   sudo ./extend_online.sh -l datavg/data -s +200M              # use free space in the volume group
#   sudo ./extend_online.sh -l datavg/data -s +200M -a /dev/sdc  # add a new disk to the group first
#   sudo ./extend_online.sh -l datavg/data -s +100%FREE          # take all the free space
# XFS and ext4 both grow online. Neither is shrunk here: XFS cannot shrink at all.
# Exit codes: 0 grown, 2 failed, 3 usage error.
set -euo pipefail

lv="" size="" add=""
while getopts "l:s:a:h" opt; do
  case $opt in
    l) lv=$OPTARG ;;
    s) size=$OPTARG ;;
    a) add=$OPTARG ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
[ -n "$lv" ] && [ -n "$size" ] || { echo "UNKNOWN - give the volume (-l vg/lv) and the size to add (-s +200M)"; exit 3; }
[[ $size =~ ^\+([0-9]+[MGT]|[0-9]+%FREE)$ ]] || { echo "UNKNOWN - size must look like +200M, +2G or +100%FREE"; exit 3; }
[ "$(id -u)" -eq 0 ] || { echo "UNKNOWN - run as root"; exit 3; }
fail() { echo "FAILED - $*"; exit 2; }

vg=${lv%%/*}
lvs "$lv" > /dev/null 2>&1 || fail "logical volume $lv not found"
dev=/dev/$lv
mnt=$(findmnt -n -o TARGET "$dev" || true)
[ -n "$mnt" ] || fail "$lv is not mounted (this script is for online growth)"

if [ -n "$add" ]; then
  [ -b "$add" ] || fail "$add is not a block device"
  owner=$(pvs --noheadings -o vg_name "$add" 2> /dev/null | tr -d ' ' || true)
  if [ -z "$owner" ]; then
    pvcreate -q "$add" > /dev/null && vgextend -q "$vg" "$add" > /dev/null
    echo "added $add to $vg"
  elif [ "$owner" != "$vg" ]; then
    fail "$add belongs to volume group $owner"
  fi
fi

if [[ $size != *%FREE ]]; then
  want=$(numfmt --from=iec "${size#+}")
  free=$(vgs --noheadings --units b --nosuffix -o vg_free "$vg" | tr -d ' ')
  [ "$want" -le "$free" ] || fail "$vg has $(numfmt --to=iec "$free") free, $size needed: add a disk with -a"
fi

before=$(df -B1 --output=size "$mnt" | tail -n 1 | tr -d ' ')
if [[ $size == *%FREE ]]; then lvextend -q -r -l "$size" "$lv" > /dev/null; else lvextend -q -r -L "$size" "$lv" > /dev/null; fi
after=$(df -B1 --output=size "$mnt" | tail -n 1 | tr -d ' ')
[ "$after" -gt "$before" ] || fail "the filesystem on $mnt did not grow"
findmnt -n "$mnt" > /dev/null || fail "$mnt is no longer mounted"
echo "OK - $mnt grew from $(numfmt --to=iec "$before") to $(numfmt --to=iec "$after") and stayed mounted"
