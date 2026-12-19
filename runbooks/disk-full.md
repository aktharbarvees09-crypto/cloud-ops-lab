# Runbook: disk space low / disk full

**Alerts:** `HostDiskSpaceLow` (warning, <15% free), `HostDiskSpaceCritical` (critical, <5% free), `HostDiskWillFillIn4Hours` (warning), Ansible patch pre-check failure.

**Impact:** when a filesystem fills, writes fail. Databases can crash or corrupt, logs stop, package updates fail half-way, and SSH logins can fail.

## 1. Confirm

```bash
df -hT                      # which filesystem, how full
df -i                       # inodes: "full" can also mean no inodes left
```

## 2. Contain (if critical)

Free a little space fast so services keep running. Do not delete data you do not understand.

```bash
sudo journalctl --vacuum-size=200M          # trim the systemd journal
sudo dnf clean all  ||  sudo apt-get clean  # package caches
```

## 3. Diagnose: what is using the space?

```bash
sudo du -xh --max-depth=1 /var | sort -rh | head -15     # -x: stay on this filesystem
sudo find /var/log -xdev -type f -size +100M -exec ls -lh {} +
sudo lsof +L1                                           # deleted files still held open by a process
```

`lsof +L1` matters: if a large log was deleted while a process still has it open, `df` stays full until that process is restarted or the file is truncated.

## 4. Fix

| Cause | Fix |
|---|---|
| Log file growing without rotation | Truncate safely with `sudo truncate -s 0 <file>` (not `rm` while open), then fix `/etc/logrotate.d/` |
| Deleted-but-open file | Restart the owning service (`systemctl restart <svc>`) in a maintenance window |
| Old kernels filling `/boot` | `sudo dnf remove --oldinstallonly --setopt installonly_limit=2 kernel` or `sudo apt autoremove --purge` |
| Container images and volumes | `docker system df`, then `docker image prune -a` (check nothing needed is removed) |
| Genuine growth (data) | Extend the volume online with LVM (below) and plan capacity |

Extend an LVM volume online (XFS or ext4), after adding disk space to the volume group:

```bash
sudo vgs                                          # free space in the VG?
sudo lvextend -r -L +5G /dev/mapper/vg_data-lv_var   # -r grows the filesystem too
df -h /var
```

## 5. Verify

- `df -h` shows a healthy margin (>20% free).
- The alert resolves in Prometheus/Alertmanager.
- Affected services are healthy: `systemctl status <svc>` and `../05-ops-scripts/healthcheck.sh`.

## 6. Record

Open a post-incident review ([template](post-incident-review-template.md)) if it paged, and fix the root cause: log rotation, retention, or a capacity plan.
