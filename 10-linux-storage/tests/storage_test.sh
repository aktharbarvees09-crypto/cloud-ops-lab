#!/usr/bin/env bash
# storage_test.sh - end-to-end storage test on a real Linux machine. Run as root (GitHub Actions does).
# Uses three throwaway loop-device disks, and removes everything it made when it finishes.
set -euo pipefail

lab=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d /var/tmp/storage-test.XXXXXX)
vg=labvg failures=0 writer="" loops=()
iqn=iqn.2026-12.lab.storage:labvg-lun0
initiator=iqn.2026-12.lab.client:ci

cleanup() {
  set +e
  [ -n "$writer" ] && kill "$writer" 2> /dev/null
  umount /mnt/lab-nfs /mnt/lab-iscsi 2> /dev/null
  iscsiadm -m node -T "$iqn" -p 127.0.0.1 --logout > /dev/null 2>&1
  "$lab/iscsi_target.sh" -l "$vg/lun0" -x > /dev/null 2>&1
  "$lab/nfs_export.sh" -p /srv/data/share -x > /dev/null 2>&1
  umount /srv/data /srv/logs 2> /dev/null
  sed -i '\# /srv/\(data\|logs\) #d' /etc/fstab
  vgremove -q -f -y "$vg" > /dev/null 2>&1
  for l in "${loops[@]}"; do pvremove -q -y "$l" > /dev/null 2>&1; losetup -d "$l"; done
  rm -rf "$work"
}
trap cleanup EXIT

step() { echo; echo "### $*"; }
expect_exit() {
  local want=$1; shift
  local got=0
  "$@" > "$work/out.txt" 2>&1 || got=$?
  sed 's/^/    /' "$work/out.txt"
  if [ "$got" -eq "$want" ]; then echo "  ok: exit $got as expected"
  else echo "  NOT OK: expected exit $want, got $got"; failures=$((failures + 1)); fi
}
expect_output() {
  if grep -q -- "$1" "$work/out.txt"; then echo "  ok: output mentions '$1'"
  else echo "  NOT OK: output does not mention '$1'"; failures=$((failures + 1)); fi
}
check() {
  local desc=$1; shift
  if "$@" > /dev/null 2>&1; then echo "  ok: $desc"; else echo "  NOT OK: $desc"; failures=$((failures + 1)); fi
}
tree_sum() { (cd "$1" && find . -type f -exec sha256sum {} + | sort | sha256sum); }
mount_id() { awk -v m="$1" '$5 == m {print $1}' /proc/self/mountinfo; }

step "Three spare 600 MiB disks (loop devices)"
for i in 1 2 3; do
  truncate -s 600M "$work/disk$i.img"
  loops+=("$(losetup -f --show "$work/disk$i.img")")
done
echo "  disks: ${loops[*]}"

step "Build the volume group: data (XFS) and logs (ext4), mounted from fstab by UUID"
expect_exit 0 "$lab/setup_lvm.sh" -g "$vg" "${loops[0]}"
check "/srv/data is XFS" test "$(findmnt -n -o FSTYPE /srv/data)" = xfs
check "/srv/logs is ext4" test "$(findmnt -n -o FSTYPE /srv/logs)" = ext4
expect_exit 0 "$lab/setup_lvm.sh" -g "$vg" "${loops[0]}"
check "running it again changes nothing (no duplicate fstab lines)" test "$(grep -c ' /srv/\(data\|logs\) ' /etc/fstab)" = 2
mkfs.ext4 -q "${loops[2]}"
expect_exit 2 "$lab/setup_lvm.sh" -g "$vg" "${loops[2]}"
expect_output "already has a filesystem"
wipefs -q -a "${loops[2]}"

step "Disk full: the health check goes CRITICAL"
dd if=/dev/urandom of=/srv/data/important.bin bs=1M count=20 status=none
size=$(df -BM --output=size /srv/data | tail -n 1 | tr -dc 0-9)
used=$(df -BM --output=used /srv/data | tail -n 1 | tr -dc 0-9)
fallocate -l "$(( size * 93 / 100 - used ))M" /srv/data/fill.bin
expect_exit 2 "$lab/storage_check.sh" -m /srv/data
expect_output "CRITICAL - /srv/data 9"
expect_exit 2 "$lab/extend_online.sh" -l "$vg/data" -s +5G
expect_output "free"

step "Grow /srv/data online while an application keeps writing to it"
sum_before=$(sha256sum < /srv/data/important.bin)
id_before=$(mount_id /srv/data)
( i=0; while :; do echo "line $i" >> /srv/data/app.log || exit 1; i=$((i + 1)); sleep 0.02; done ) &
writer=$!
sleep 1
expect_exit 0 "$lab/extend_online.sh" -l "$vg/data" -s +400M -a "${loops[1]}"
expect_output "stayed mounted"
lines_then=$(wc -l < /srv/data/app.log); sleep 1
check "the application kept writing during and after the growth" test "$(wc -l < /srv/data/app.log)" -gt "$lines_then"
check "the writer had no I/O errors" kill -0 "$writer"
kill "$writer"; wait "$writer" 2> /dev/null || true; writer=""
check "never unmounted (same mount ID)" test "$(mount_id /srv/data)" = "$id_before"
check "existing data unchanged" test "$(sha256sum < /srv/data/important.bin)" = "$sum_before"
expect_exit 0 "$lab/storage_check.sh" -m /srv/data

step "Snapshot before a risky change, then roll the change back"
mkdir -p /srv/logs/app
for i in $(seq 1 50); do echo "setting_$i = $RANDOM" > "/srv/logs/app/conf$i.ini"; done
sum_before=$(tree_sum /srv/logs)
expect_exit 0 "$lab/snapshot.sh" create "$vg/logs" 64M
rm -rf /srv/logs/app && echo "half-applied upgrade" > /srv/logs/broken.txt && sync     # the bad change
expect_exit 0 "$lab/snapshot.sh" status "$vg/logs"
expect_exit 0 "$lab/snapshot.sh" rollback "$vg/logs"
check "all 50 files are back exactly as they were" test "$(tree_sum /srv/logs)" = "$sum_before"
check "the bad change is gone" test ! -e /srv/logs/broken.txt
check "/srv/logs is mounted again" findmnt -n /srv/logs
check "the snapshot was merged away" bash -c "! lvs $vg/logs_pre"

step "A snapshot that fills up is lost: the check catches it"
expect_exit 0 "$lab/snapshot.sh" create "$vg/logs" 8M
dd if=/dev/urandom of=/srv/logs/big.bin bs=1M count=24 status=none && sync
expect_exit 2 "$lab/snapshot.sh" status "$vg/logs"
expect_output "invalid"
expect_exit 2 "$lab/storage_check.sh" -m /srv/logs
expect_output "CRITICAL - snapshot $vg/logs_pre of logs is invalid"
if grep -q "snapshot $vg/logs of" "$work/out.txt"; then echo "  NOT OK: the origin volume was reported as a snapshot"; failures=$((failures + 1))
else echo "  ok: only the snapshot is reported, not its origin volume"; fi
expect_exit 0 "$lab/snapshot.sh" remove "$vg/logs"
rm -f /srv/logs/big.bin

step "NFS share with root_squash, writable only by one group"
groupadd -f nfslab
id labuser > /dev/null 2>&1 || useradd -M -g nfslab labuser
expect_exit 2 "$lab/nfs_export.sh" -p /srv/data/share -c '*'
expect_output "refusing"
expect_exit 0 "$lab/nfs_export.sh" -p /srv/data/share -c 127.0.0.1 -g nfslab
mkdir -p /mnt/lab-nfs
mount -t nfs4 127.0.0.1:/srv/data/share /mnt/lab-nfs
check "root on the client is squashed and cannot write" bash -c "! echo x > /mnt/lab-nfs/root.txt"
check "a member of nfslab can write" runuser -u labuser -- sh -c 'echo hello > /mnt/lab-nfs/hello.txt'
check "the file on the server belongs to labuser" test "$(stat -c %U /srv/data/share/hello.txt)" = labuser
expect_exit 0 "$lab/storage_check.sh" -m /mnt/lab-nfs
umount /mnt/lab-nfs

step "iSCSI disk for one initiator, protected by CHAP"
lvcreate -q -y -L 64M -n lun0 "$vg" > /dev/null
printf 'Lab-chap-2026x\n' > "$work/chap"
echo "InitiatorName=$initiator" > /etc/iscsi/initiatorname.iscsi
systemctl restart iscsid
expect_exit 0 "$lab/iscsi_target.sh" -l "$vg/lun0" -i "$initiator" -u labci -P "$work/chap"
iscsiadm -m discovery -t sendtargets -p 127.0.0.1 > /dev/null
node() { iscsiadm -m node -T "$iqn" -p 127.0.0.1 "$@"; }
node -o update -n node.session.auth.authmethod -v CHAP
node -o update -n node.session.auth.username -v labci
node -o update -n node.session.auth.password -v Wrong-secret-1
node -o update -n node.session.initial_login_retry_max -v 1
check "login with the wrong CHAP secret is refused" bash -c "! iscsiadm -m node -T $iqn -p 127.0.0.1 --login"
node -o update -n node.session.auth.password -v "$(head -n 1 "$work/chap")"
check "login with the right CHAP secret works" node --login
disk=""
for _ in $(seq 1 40); do
  disk=$(lsblk -dn -o NAME,TRAN | awk '$2 == "iscsi" {print "/dev/" $1; exit}')
  [ -n "$disk" ] && [ "$(blockdev --getsize64 "$disk" 2>/dev/null || echo 0)" -gt 0 ] && break; sleep 0.5
done
echo "  iSCSI disk on this host: ${disk:-none}"
check "the iSCSI disk appeared" test -b "$disk"
mkfs.ext4 -q "$disk"
mkdir -p /mnt/lab-iscsi && mount "$disk" /mnt/lab-iscsi
dd if=/dev/urandom of=/mnt/lab-iscsi/data.bin bs=1M count=10 status=none && sync
sum=$(sha256sum < /mnt/lab-iscsi/data.bin)
umount /mnt/lab-iscsi && mount "$disk" /mnt/lab-iscsi
check "data written over iSCSI reads back the same after a remount" test "$(sha256sum < /mnt/lab-iscsi/data.bin)" = "$sum"
expect_exit 0 "$lab/storage_check.sh" -m /mnt/lab-iscsi -i 1
umount /mnt/lab-iscsi
node --logout > /dev/null
expect_exit 2 "$lab/storage_check.sh" -m /srv/data -i 1
expect_output "0 iSCSI session(s), expected 1"

step "Final health check"
expect_exit 0 "$lab/storage_check.sh" -m /srv/data -m /srv/logs

echo
if [ "$failures" -eq 0 ]; then echo "ALL STORAGE TESTS PASSED"; else echo "$failures STORAGE TEST(S) FAILED"; exit 1; fi
