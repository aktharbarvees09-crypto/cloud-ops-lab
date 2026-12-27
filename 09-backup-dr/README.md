# Lab 09 – Backup and disaster recovery

PostgreSQL backups that are proven to restore. Each backup carries a checksum and a manifest of every table, and a restore drill compares the restored data against that manifest and measures recovery time (RTO) and data age (RPO).

| File | What it does |
|---|---|
| `backup.sh` | Consistent backup (`pg_dump` from an exported snapshot), SHA-256 checksum, data manifest, optional AES-256 encryption, retention |
| `restore_drill.sh` | Checksum check, decryption, restore, row-by-row data comparison, RTO and RPO against targets |
| `manifest.sql` | One line per table: row count and an MD5 of all rows in a fixed order |
| `tests/dr_test.sh` | End-to-end disaster test against a real PostgreSQL server |

## Why a manifest

A backup job that exits 0 only proves that a file was written. The manifest records what was in the database at the moment of the backup. `backup.sh` takes it inside the same transaction snapshot that `pg_dump` uses, so the two always agree, even while the application keeps writing. After a restore, the same query runs on the restored database. Any missing row, changed value or truncated table shows up as a difference.

## Run it

Connection settings come from the usual `PG*` variables or `~/.pgpass`.

```bash
cd 09-backup-dr
export PGHOST=localhost PGUSER=postgres
createdb bank && psql -d bank -f tests/seed.sql      # 2,000 customers, 3,000 accounts, 20,000 payments

./backup.sh -d bank                                  # backups/bank-<UTC time>.dump + .sha256 + .manifest
./restore_drill.sh -d bank                           # restores into bank_drill, verifies, then drops it
```

```
OK - bank-20261227T143328Z.dump written: 3 tables, 324 KiB, 0s, encrypted: no, removed 0 old backup(s)
== Drill: bank-20261227T143328Z.dump -> database bank_drill
PASS  checksum matches
PASS  restored in 0s
PASS  3 tables and 25000 rows match the manifest (row counts and content checksums)
PASS  RTO 0s (target 300s)
PASS  RPO: backup is 0h old (target under 24h)
OK - restore drill passed
```

Encrypted backups (the passphrase file should be readable only by the backup user, and kept away from the backups):

```bash
./backup.sh -d bank -p /etc/backup/passphrase        # bank-<time>.dump.enc
./restore_drill.sh -d bank -p /etc/backup/passphrase
```

Real recovery after the database is lost: restore into the original name. This needs `-f`, so a drill can never replace a live database by accident.

```bash
./restore_drill.sh -d bank -t bank -f
```

Exit codes: 0 verified and within targets, 1 verified but RTO or RPO missed, 2 failed or data does not match, 3 usage error. A failed drill keeps the `_drill` database so you can investigate it.

## Break it / fix it

The test script does all of these. Try them by hand too:

| Do this | Expected result |
|---|---|
| Write to `payments` in a loop while `backup.sh` runs | Drill still passes: the manifest and the dump come from the same snapshot |
| `dropdb bank`, then restore with `-t bank -f` | Database is back with the data as it was at the backup; rows written later are the RPO loss |
| Change one byte of a `.dump` file | `FAILED - checksum mismatch` |
| Edit a row count in the `.manifest` | `FAILED - restored data does not match the backup manifest`, with a diff |
| Restore an `.enc` backup without the passphrase, or with the wrong one | `FAILED`, exit 2 |
| `./restore_drill.sh -d bank -a 0` (RPO target of 0 hours) | `WARN  RPO`, exit 1 |

## Schedule it

```cron
# Nightly backup at 01:30, keep 14; weekly restore drill on Sunday at 03:00
30 1 * * *  backup  /opt/dr/backup.sh -d bank -o /backups -k 14 -p /etc/backup/passphrase >> /var/log/backup.log 2>&1
0  3 * * 0  backup  /opt/dr/restore_drill.sh -d bank -o /backups -p /etc/backup/passphrase >> /var/log/restore-drill.log 2>&1
```

Copy the backups off the server (another region, or object storage with versioning as in Lab 03). A backup on the same disk as the database is not disaster recovery. Alert on a non-zero exit from either job, for example with a Zabbix trapper item as in Lab 08.

## Limits

- Logical backups (`pg_dump`) suit small and medium databases. Large databases with tight RPO need physical backups and WAL archiving (`pg_basebackup`, pgBackRest) for point-in-time recovery.
- Use `pg_dump` and `pg_restore` from the same major version as the server. A dump made by a newer `pg_dump` cannot be restored into an older server (CI found this: a PostgreSQL 18 dump fails on a 16 server with `unrecognized configuration parameter "transaction_timeout"`). `restore_drill.sh` checks this first and says so.
- The manifest reads every row, so on very large tables run the drill on a replica or a restored copy, not on the primary.

## CI

GitHub Actions runs `tests/dr_test.sh` against a PostgreSQL 18 service container on every commit, so each row of the table above is checked automatically.
My notes: I ran the restore drill. A backup only counts once it has been restored and checked.
