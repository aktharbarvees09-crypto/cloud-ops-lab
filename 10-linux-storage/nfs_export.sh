#!/usr/bin/env bash
# nfs_export.sh - share a directory over NFS with safe defaults: root_squash, sync and named clients only.
#   sudo ./nfs_export.sh -p /srv/data/share -c 10.0.0.0/24 -g nfsusers   # read-write for one subnet
#   sudo ./nfs_export.sh -p /srv/data/share -c 10.0.0.0/24 -r            # read-only
#   sudo ./nfs_export.sh -p /srv/data/share -x                           # stop sharing it
# The export goes in its own file under /etc/exports.d, so /etc/exports is never edited.
# Exit codes: 0 done, 2 failed, 3 usage error.
set -euo pipefail

path="" client="" group="" mode=rw remove=0
while getopts "p:c:g:rxh" opt; do
  case $opt in
    p) path=$OPTARG ;;
    c) client=$OPTARG ;;
    g) group=$OPTARG ;;
    r) mode=ro ;;
    x) remove=1 ;;
    h) sed -n '2,7p' "$0"; exit 0 ;;
    *) sed -n '2,7p' "$0"; exit 3 ;;
  esac
done
[[ $path == /* ]] || { echo "UNKNOWN - give the directory to share as an absolute path (-p)"; exit 3; }
[ "$(id -u)" -eq 0 ] || { echo "UNKNOWN - run as root"; exit 3; }
fail() { echo "FAILED - $*"; exit 2; }
conf="/etc/exports.d/$(echo "${path#/}" | tr '/' '_').exports"

if [ "$remove" -eq 1 ]; then
  rm -f "$conf"
  exportfs -ra
  echo "OK - $path is no longer shared"
  exit 0
fi

[ -n "$client" ] || { echo "UNKNOWN - give the clients allowed to mount it (-c host, IP or subnet)"; exit 3; }
case $client in
  '*'|0.0.0.0/0) fail "refusing to share $path with every host: name the clients or the subnet" ;;
esac
mkdir -p "$path" /etc/exports.d
if [ -n "$group" ]; then
  getent group "$group" > /dev/null || fail "group $group does not exist"
  chgrp "$group" "$path"
  chmod 2770 "$path"      # group members can write, new files keep the group, others cannot read
fi
echo "\"$path\" $client($mode,sync,root_squash,no_subtree_check)" > "$conf"
exportfs -ra || fail "exportfs rejected $conf"
grep -qF "$path" <<< "$(exportfs -v)" || fail "$path does not appear in exportfs -v"
echo "OK - $path shared $mode with $client (root_squash: root on a client gets no root rights here)"
