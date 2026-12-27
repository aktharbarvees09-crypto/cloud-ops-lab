#!/usr/bin/env bash
# iscsi_target.sh - present a logical volume as an iSCSI disk (tgt), for one initiator, with CHAP.
#   sudo ./iscsi_target.sh -l datavg/lun0 -i iqn.2026-12.lab.client:web01 -u web01 -P /etc/iscsi-lab/chap
#   sudo ./iscsi_target.sh -l datavg/lun0 -x                            # stop presenting it
# The CHAP secret is read from a file (12-16 characters), never from the command line.
# Exit codes: 0 done, 2 failed, 3 usage error.
set -euo pipefail

lv="" initiator="" user="" passfile="" remove=0
while getopts "l:i:u:P:xh" opt; do
  case $opt in
    l) lv=$OPTARG ;;
    i) initiator=$OPTARG ;;
    u) user=$OPTARG ;;
    P) passfile=$OPTARG ;;
    x) remove=1 ;;
    h) sed -n '2,6p' "$0"; exit 0 ;;
    *) sed -n '2,6p' "$0"; exit 3 ;;
  esac
done
[[ $lv == */* ]] || { echo "UNKNOWN - give the logical volume (-l vg/lv)"; exit 3; }
[ "$(id -u)" -eq 0 ] || { echo "UNKNOWN - run as root"; exit 3; }
fail() { echo "FAILED - $*"; exit 2; }
iqn="iqn.2026-12.lab.storage:$(echo "$lv" | tr '/' '-')"
conf="/etc/tgt/conf.d/$(echo "$lv" | tr '/' '-').conf"

if [ "$remove" -eq 1 ]; then
  rm -f "$conf"
  tgt-admin --delete "$iqn" > /dev/null 2>&1 || true
  echo "OK - $iqn removed"
  exit 0
fi

[ -b "/dev/$lv" ] || fail "/dev/$lv not found"
[[ $initiator == iqn.* ]] || { echo "UNKNOWN - give the initiator name allowed to log in (-i iqn....)"; exit 3; }
[ -n "$user" ] && [ -r "$passfile" ] || { echo "UNKNOWN - give the CHAP user (-u) and a readable secret file (-P)"; exit 3; }
secret=$(head -n 1 "$passfile")
[ "${#secret}" -ge 12 ] && [ "${#secret}" -le 16 ] || fail "CHAP secret must be 12 to 16 characters"

mkdir -p /etc/tgt/conf.d
umask 077
cat > "$conf" << CONF
<target $iqn>
    backing-store /dev/$lv
    initiator-name $initiator
    incominguser $user $secret
</target>
CONF
tgt-admin --update "$iqn" -f > /dev/null || fail "tgt-admin could not load $conf"
grep -q "Backing store path: /dev/$lv" <<< "$(tgtadm --lld iscsi --mode target --op show)" || fail "the LUN for /dev/$lv is not listed by tgtadm"
echo "OK - /dev/$lv presented as $iqn to $initiator (CHAP user $user)"
