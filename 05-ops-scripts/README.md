# Lab 05 – Operations scripts (Bash and Python)

Small, tested tools of the kind that remove repetitive manual work.

| Script | What it does | Skills |
|---|---|---|
| `healthcheck.sh` | Checks load, memory, disk space, inodes, systemd services and TLS certificate expiry. Prints text or JSON lines, and exits 0/1/2 (OK/WARNING/CRITICAL) so cron, Nagios or Zabbix can use it. | Bash, Linux internals (`/proc`, `df`, `systemctl`), OpenSSL, monitoring conventions |
| `verify_backup.py` | Proves a backup or migration is complete and uncorrupted by comparing SHA-256 checksums: finds missing, extra and changed files. Can save a manifest before a copy and check the destination after cut-over. | Python, data integrity, backup and DR verification |

Both are covered by `pytest` tests in `tests/`, which also run in CI.

## healthcheck.sh

```bash
./healthcheck.sh                                   # defaults: disk warn 80% / crit 90%, memory warn 90%
./healthcheck.sh -s sshd,chronyd -c localhost:8443 # also check services and a TLS endpoint
./healthcheck.sh -d 70 -D 85 -C 30                 # custom thresholds
./healthcheck.sh -j | jq -c 'select(.level != "OK")'   # only problems, as JSON
```

Example output:

```
Health check for web01 at 2026-12-20 09:00:01 +04
OK    load                     1-min load 0.12 on 2 cores
OK    memory                   41% used
WARN  disk /var                84% used (warn 80%)
OK    inodes /var              6% used
OK    service sshd             active
WARN  cert localhost:8443      expires in 9 days (Dec 29 20:07:41 2026 GMT)
RESULT: WARNING
```

Run it from cron every 5 minutes:

```
*/5 * * * * /opt/ops/healthcheck.sh -s nginx -j >> /var/log/healthcheck.jsonl 2>&1
```

## verify_backup.py

Typical migration flow (for example, on-premises file server → cloud storage):

```bash
# 1. Before the copy: record checksums of the source
./verify_backup.py manifest /srv/share -o share-manifest.json

# 2. Copy the data (rsync, aws s3 sync, robocopy, ...)

# 3. Before cut-over: check the copy against the manifest
./verify_backup.py check share-manifest.json /mnt/restored-share
#    exit 0 -> safe to cut over;  exit 1 -> fix the listed files first

# Or compare two live trees directly, skipping temporary files
./verify_backup.py --ignore '*.tmp' --ignore '.cache/*' compare /srv/share /mnt/copy
```

## Tests

```bash
pip install pytest
python -m pytest -q 05-ops-scripts/tests
```

## Exercises

1. Copy a folder, change one byte in one file (`printf 'X' | dd of=file conv=notrunc`), and see `verify_backup.py` catch it even though the size is the same.
2. Run `healthcheck.sh -c localhost:8443` against Lab 01's Nginx. Regenerate the certificate with `DAYS=5 FORCE=1 ./nginx/gen-certs.sh`, restart Nginx, and watch the check go CRITICAL.
3. Add a new check to `healthcheck.sh`, for example NTP sync via `timedatectl show -p NTPSynchronized`, and a test for it.
