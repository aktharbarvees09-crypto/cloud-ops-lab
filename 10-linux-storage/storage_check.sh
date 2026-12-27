#!/usr/bin/env bash
# storage_check.sh - storage health check for monitoring (Nagios/Zabbix exit codes).
#   ./storage_check.sh                       # every local and NFS filesystem, LVM snapshots, volume groups
#   ./storage_check.sh -w 75 -c 85 -m /srv/data -m /srv/logs
#   ./storage_check.sh -i 1                  # also expect at least 1 iSCSI session
# Checks: space and inode use per filesystem, NFS mounts that hang, LVM snapshots filling up or invalid,
# iSCSI sessions. Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN.
set -uo pipefail

warn=80 crit=90 sessions="" mounts=()
while getopts "w:c:m:i:h" opt; do
  case $opt in
    w) warn=$OPTARG ;;
    c) crit=$OPTARG ;;
    m) mounts+=("$OPTARG") ;;
    i) sessions=$OPTARG ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
[[ $warn =~ ^[0-9]+$ && $crit =~ ^[0-9]+$ && $warn -lt $crit ]] || { echo "UNKNOWN - -w must be lower than -c"; exit 3; }

status=0 lines=()
report() {  # level (0/1/2), message
  local tag=OK
  [ "$1" -eq 1 ] && tag=WARNING
  [ "$1" -eq 2 ] && tag=CRITICAL
  lines+=("$tag - $2")
  [ "$1" -gt "$status" ] && status=$1
}
level() {  # percentage -> 0/1/2
  if [ "$1" -ge "$crit" ]; then echo 2; elif [ "$1" -ge "$warn" ]; then echo 1; else echo 0; fi
}

if [ "${#mounts[@]}" -eq 0 ]; then
  mapfile -t mounts < <(findmnt -rn -t xfs,ext4,ext3,btrfs,nfs,nfs4 -o TARGET)
fi
for m in "${mounts[@]}"; do
  fstype=$(findmnt -n -o FSTYPE "$m" 2> /dev/null)
  if [ -z "$fstype" ]; then report 2 "$m is not mounted"; continue; fi
  if [[ $fstype == nfs* ]] && ! timeout -k 2 5 stat -f "$m" > /dev/null 2>&1; then
    report 2 "$m ($fstype from $(findmnt -n -o SOURCE "$m")) is not responding"
    continue
  fi
  read -r used iused < <(timeout -k 2 5 df --output=pcent,ipcent "$m" | tail -n 1 | tr -d '%')
  [[ $iused =~ ^[0-9]+$ ]] || iused=0      # some filesystems (NFS, btrfs) report no inode numbers
  l=$(level "$used"); report "$l" "$m $used% space used ($fstype)"
  li=$(level "$iused"); [ "$li" -gt 0 ] && report "$li" "$m $iused% inodes used"
done

if command -v lvs > /dev/null && [ "$(id -u)" -eq 0 ]; then
  while IFS='|' read -r vg name attr pct origin; do
    name=${name// /}; vg=${vg// /}
    attr=${attr// /}
    [[ ${attr:0:1} == [sS] ]] || continue            # first attribute s/S: copy-on-write snapshot (o = its origin)
    if [ "${attr:0:1}" = "S" ] || [ "${attr:4:1}" = "I" ]; then report 2 "snapshot $vg/$name of $origin is invalid (it filled up)"; continue; fi
    p=${pct%.*}; p=${p// /}
    report "$(level "${p:-0}")" "snapshot $vg/$name of $origin ${p:-0}% full"
  done < <(lvs --noheadings --separator '|' -o vg_name,lv_name,lv_attr,snap_percent,origin 2> /dev/null)
  while read -r vg free; do
    lines+=("INFO - volume group $vg has $free free")
  done < <(vgs --noheadings --units g -o vg_name,vg_free 2> /dev/null)
fi

if [ -n "$sessions" ]; then
  have=$(iscsiadm -m session 2> /dev/null | grep -c '^tcp:')
  if [ "$have" -lt "$sessions" ]; then report 2 "$have iSCSI session(s), expected $sessions"
  else report 0 "$have iSCSI session(s)"; fi
fi

problems=$(printf '%s\n' "${lines[@]}" | grep -cE '^(WARNING|CRITICAL)')
case $status in
  0) echo "OK - storage healthy (${#mounts[@]} filesystems checked)" ;;
  1) echo "WARNING - $problems storage problem(s)" ;;
  2) echo "CRITICAL - $problems storage problem(s)" ;;
esac
for tag in CRITICAL WARNING OK INFO; do printf '%s\n' "${lines[@]}" | grep "^$tag "; done  # worst first
exit "$status"
