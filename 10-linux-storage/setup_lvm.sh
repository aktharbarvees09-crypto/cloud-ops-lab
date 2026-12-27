#!/usr/bin/env bash
# setup_lvm.sh - build a volume group from spare disks with two mounted logical volumes.
#   sudo ./setup_lvm.sh -g datavg /dev/sdb               # data (XFS, 60% of the group) and logs (ext4, 20%)
#   sudo ./setup_lvm.sh -g datavg -m /srv /dev/sdb /dev/sdc
# 20% of the group stays free for snapshots and growth. Safe to run again: existing pieces are kept.
# Mounts are added to /etc/fstab by UUID with nofail, so a missing disk cannot stop the server from booting.
# Exit codes: 0 done, 2 failed, 3 usage error.
set -euo pipefail

vg="" base=/srv
while getopts "g:m:h" opt; do
  case $opt in
    g) vg=$OPTARG ;;
    m) base=$OPTARG ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
shift $((OPTIND - 1))
[ -n "$vg" ] && [ "$#" -ge 1 ] || { echo "UNKNOWN - give a volume group name (-g) and at least one disk"; exit 3; }
[ "$(id -u)" -eq 0 ] || { echo "UNKNOWN - run as root"; exit 3; }
fail() { echo "FAILED - $*"; exit 2; }

for disk in "$@"; do
  [ -b "$disk" ] || fail "$disk is not a block device"
  owner=$(pvs --noheadings -o vg_name "$disk" 2> /dev/null | tr -d ' ' || true)
  if [ -n "$owner" ] && [ "$owner" != "$vg" ]; then fail "$disk already belongs to volume group $owner"; fi
  if [ -z "$owner" ]; then
    # Refuse a disk that holds a filesystem or partition table: it is probably in use
    if [ -n "$(blkid -o value -s TYPE "$disk" 2> /dev/null || true)" ] || [ -n "$(blkid -o value -s PTTYPE "$disk" 2> /dev/null || true)" ]; then
      fail "$disk already has a filesystem or partition table; wipe it yourself if it is really spare"
    fi
    pvcreate -q "$disk" > /dev/null
    if vgs "$vg" > /dev/null 2>&1; then vgextend -q "$vg" "$disk" > /dev/null; else vgcreate -q "$vg" "$disk" > /dev/null; fi
    echo "added $disk to $vg"
  fi
done

make_lv() {  # name, size as % of the group, filesystem
  local name=$1 pct=$2 fs=$3 dev="/dev/$vg/$1" mnt="$base/$1" uuid
  if ! lvs "$vg/$name" > /dev/null 2>&1; then
    lvcreate -q -y -l "${pct}%VG" -n "$name" "$vg" > /dev/null
    echo "created $vg/$name (${pct}% of the group)"
  fi
  if [ -z "$(blkid -o value -s TYPE "$dev" 2> /dev/null || true)" ]; then
    case $fs in
      xfs) mkfs.xfs -q -L "$name" "$dev" ;;
      ext4) mkfs.ext4 -q -L "$name" "$dev" ;;
    esac
  fi
  uuid=$(blkid -o value -s UUID "$dev")
  mkdir -p "$mnt"
  if ! grep -q "^UUID=$uuid " /etc/fstab; then
    echo "UUID=$uuid $mnt $fs defaults,nofail 0 2" >> /etc/fstab
  fi
  findmnt -n "$mnt" > /dev/null || mount "$mnt"
  echo "$vg/$name: $fs mounted at $mnt"
}
make_lv data 60 xfs
make_lv logs 20 ext4

free=$(vgs --noheadings --units m -o vg_free "$vg" | tr -d ' ')
echo "OK - volume group $vg ready, $free free for snapshots and growth"
