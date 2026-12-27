# Lab 10 – Linux storage

Everyday storage administration on Linux, scripted and tested end to end: LVM volume groups, growing a filesystem while it is in use, a snapshot before a risky change with rollback, NFS and iSCSI shares, and a storage health check for monitoring.

| File | What it does |
|---|---|
| `setup_lvm.sh` | Volume group from spare disks; `data` (XFS) and `logs` (ext4) volumes mounted from `/etc/fstab` by UUID with `nofail`; refuses disks that already hold a filesystem |
| `extend_online.sh` | Grows a volume and its filesystem while mounted, optionally adding a new disk first; checks free space before it starts |
| `snapshot.sh` | Snapshot before a change, status (warns at 80% full), rollback (merge), remove |
| `nfs_export.sh` | NFS export in its own file under `/etc/exports.d` with `sync,root_squash`; refuses to share with every host; group-only write access |
| `iscsi_target.sh` | Presents a volume as an iSCSI disk (tgt) to one named initiator, with CHAP read from a file |
| `storage_check.sh` | Health check with monitoring exit codes: space and inodes per filesystem, NFS mounts that hang, snapshots filling up or lost, iSCSI sessions |
| `tests/storage_test.sh` | End-to-end test on three throwaway loop-device disks |

All scripts except `storage_check.sh` need root, and all print one `OK`, `FAILED` or `UNKNOWN` line with exit codes 0, 2 or 3.

## Run it

On a test VM with spare disks (or loop devices: `truncate -s 1G disk.img && sudo losetup -f --show disk.img`):

```bash
sudo apt-get install lvm2 xfsprogs nfs-kernel-server nfs-common tgt open-iscsi   # RHEL: lvm2 xfsprogs nfs-utils scsi-target-utils iscsi-initiator-utils

sudo ./setup_lvm.sh -g datavg /dev/sdb                     # /srv/data (XFS) and /srv/logs (ext4)
./storage_check.sh -m /srv/data -m /srv/logs

sudo ./extend_online.sh -l datavg/data -s +5G -a /dev/sdc  # add a disk and grow /srv/data, still mounted

sudo ./snapshot.sh create datavg/logs 1G                   # before an upgrade
sudo ./snapshot.sh rollback datavg/logs                    # the upgrade went wrong
sudo ./snapshot.sh remove datavg/logs                      # or: the upgrade worked

sudo ./nfs_export.sh -p /srv/data/share -c 10.0.0.0/24 -g nfsusers
sudo ./iscsi_target.sh -l datavg/lun0 -i iqn.2026-12.lab.client:web01 -u web01 -P /etc/iscsi-lab/chap
```

## What the test proves

`tests/storage_test.sh` runs on a real Linux machine in GitHub Actions on every commit. Every row is a check that has to pass:

| Situation | What is checked |
|---|---|
| Build the volume group | XFS and ext4 mounted from fstab; running it again changes nothing; a disk that already has a filesystem is refused |
| Disk full | `/srv/data` filled to 93%: `storage_check.sh` goes CRITICAL; growing by more than the free space is refused |
| Grow online while an application writes | A writer appends to a file every 20 ms during the growth: it never gets an I/O error, the mount ID never changes and the existing data checksum is the same |
| Bad change, then rollback | Snapshot, delete 50 config files and write a broken file, roll back: all 50 files are back with the same checksums |
| Snapshot fills up | An 8 MiB snapshot overwhelmed with 24 MiB of writes is lost: `snapshot.sh status` and `storage_check.sh` both report it as invalid |
| NFS | Sharing with `*` is refused; root on the client is squashed and cannot write; a group member can, and the file belongs to them on the server |
| iSCSI | The wrong CHAP secret is refused; the right one logs in; the disk appears, is formatted and mounted, and data reads back the same after a remount; after logout the check reports the missing session |

## Break it / fix it

| Do this | Expected result |
|---|---|
| Fill a filesystem: `fallocate -l 900M /srv/data/big` | `CRITICAL - /srv/data 9x% space used`, exit 2. Fix: `extend_online.sh` (see the [disk-full runbook](../runbooks/disk-full.md)) |
| `extend_online.sh -s +50G` on a small group | `FAILED - datavg has ... free, +50G needed: add a disk with -a` |
| Take a small snapshot, then write a lot | `snapshot.sh status` warns at 80%, then reports `invalid` at 100%: a full snapshot cannot roll anything back |
| Keep a shell open in `/srv/logs`, then `snapshot.sh rollback` | `FAILED - /srv/logs is busy`: find the process with `fuser -vm /srv/logs` |
| Stop the NFS server while a client has it mounted | `storage_check.sh` on the client: `CRITICAL - ... is not responding` instead of hanging |

## Notes

- XFS can grow but never shrink. Size XFS volumes for today and grow them later.
- A copy-on-write snapshot slows writes to the volume and is lost if it fills up. Keep it only for the length of the change, size it for the writes you expect, and watch it with `snapshot.sh status` or `storage_check.sh`.
- `nofail` in fstab lets the server boot when a data disk is missing. Monitoring then has to notice the missing mount: `storage_check.sh -m /srv/data` reports it as CRITICAL.
- CHAP secrets live in a file readable only by root (`chmod 600`). The tgt config written by `iscsi_target.sh` is created with mode 600 for the same reason.

My notes: I grew a disk while it was in use and rolled back a bad change with the snapshot.
