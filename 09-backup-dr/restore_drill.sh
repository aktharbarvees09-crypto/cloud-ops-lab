#!/usr/bin/env bash
# restore_drill.sh - prove a backup can be restored: verify the checksum, restore it, compare every table
# with the manifest taken at backup time, and measure recovery time (RTO) and data age (RPO).
#
#   ./restore_drill.sh -d bank                    # newest bank backup -> scratch database bank_drill, then drop it
#   ./restore_drill.sh -b backups/bank-...dump.enc -p passfile
#   ./restore_drill.sh -d bank -t bank -f         # real recovery: restore into "bank", replacing it if it exists
#   ./restore_drill.sh -d bank -r 300 -a 24       # targets: RTO 300 seconds, RPO 24 hours (the defaults)
#
# Exit codes: 0 restore verified and within targets, 1 verified but a target was missed,
#             2 restore failed or the data does not match, 3 usage error.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
db="" out=./backups backup="" target="" passfile="" force=0 keep=0 rto_target=300 rpo_target_h=24

usage() { sed -n '2,12p' "$0"; }
while getopts "d:o:b:t:p:r:a:fkh" opt; do
  case $opt in
    d) db=$OPTARG ;;
    o) out=$OPTARG ;;
    b) backup=$OPTARG ;;
    t) target=$OPTARG ;;
    p) passfile=$OPTARG ;;
    r) rto_target=$OPTARG ;;
    a) rpo_target_h=$OPTARG ;;
    f) force=1 ;;
    k) keep=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 3 ;;
  esac
done

if [ -z "$backup" ]; then
  [ -n "$db" ] || { echo "UNKNOWN - give a database (-d) or a backup file (-b)"; exit 3; }
  backup=$(find "$out" -maxdepth 1 -name "${db}-*.dump*" ! -name '*.sha256' 2> /dev/null | sort | tail -n 1)
  [ -n "$backup" ] || { echo "FAILED - no backups of $db in $out"; exit 2; }
fi
[ -f "$backup" ] || { echo "FAILED - backup file $backup not found"; exit 2; }
name=$(basename "$backup")
stem=${name%%.dump*}         # bank-20261224T101500Z
db=${db:-${stem%-*}}
target=${target:-${db}_drill}
dir=$(dirname "$backup")
manifest="$dir/$stem.manifest"

if [ "$target" = "$db" ] && [ "$force" -ne 1 ]; then
  echo "UNKNOWN - restoring over $db needs -f (that replaces the live database)"
  exit 3
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAILED - $*"; exit 2; }

echo "== Drill: $name -> database $target"

# 1. The file is exactly what the backup job wrote
[ -f "$backup.sha256" ] || fail "no checksum file $name.sha256"
(cd "$dir" && sha256sum --quiet -c "$name.sha256" > /dev/null 2>&1) || fail "checksum mismatch: $name is damaged or was changed"
echo "PASS  checksum matches"
[ -f "$manifest" ] || fail "no manifest $stem.manifest to verify against"

# 2. Decrypt if needed
dump=$backup
if [[ $name == *.enc ]]; then
  [ -n "$passfile" ] || fail "$name is encrypted: give the passphrase file with -p"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in "$backup" -out "$work/restore.dump" -pass "file:$passfile" \
    2> "$work/openssl.err" || fail "decryption failed (wrong passphrase?)"
    # AES-CBC has no integrity check: a wrong passphrase can still "decrypt" (about 1 time in 256) into garbage,
  # so also check the result starts like a pg_dump archive
  [ "$(head -c 5 "$work/restore.dump")" = "PGDMP" ] || fail "decryption failed (wrong passphrase?)"
  dump="$work/restore.dump"
  echo "PASS  decrypted"
fi

# 3. A dump cannot go into an older PostgreSQL major version (newer pg_dump writes settings the old server rejects)
dumped_by=$(pg_restore -l "$dump" 2> /dev/null | sed -n 's/^; *Dumped by pg_dump version: \([0-9]*\).*/\1/p')
server=$(( $(psql -X -At -d postgres -c "SHOW server_version_num") / 10000 ))
if [ -n "$dumped_by" ] && [ "$dumped_by" -gt "$server" ]; then
  fail "backup made by pg_dump $dumped_by, server is PostgreSQL $server: restore into PostgreSQL $dumped_by or newer, or back up with pg_dump $server"
fi

# 4. Restore into the target and time it
started=$(date +%s)
exists=$(psql -X -At -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = '$target'")
if [ "$exists" = 1 ]; then
  if [ "$force" -eq 1 ] || [ "$target" = "${db}_drill" ]; then
    dropdb --force "$target"
  else
    fail "database $target already exists (use -f to replace it)"
  fi
fi
createdb "$target"
pg_restore --exit-on-error --no-owner -j 2 -d "$target" "$dump" 2> "$work/restore.err" \
  || fail "pg_restore failed: $(tail -n 3 "$work/restore.err")"
rto=$(( $(date +%s) - started ))
echo "PASS  restored in ${rto}s"

# 5. Every table has the same rows as at backup time
psql -X -q -A -t -F '|' -v ON_ERROR_STOP=1 -d "$target" -f "$here/manifest.sql" > "$work/restored.manifest"
if ! diff -u "$manifest" "$work/restored.manifest" > "$work/manifest.diff"; then
  cat "$work/manifest.diff"
  fail "restored data does not match the backup manifest"
fi
tables=$(wc -l < "$manifest")
rows=$(awk -F'|' '{s += $2} END {print s + 0}' "$manifest")
echo "PASS  $tables tables and $rows rows match the manifest (row counts and content checksums)"

# 6. Recovery point and recovery time against the targets
taken=$(date -u -d "$(sed -E 's/.*-([0-9]{8})T([0-9]{2})([0-9]{2})([0-9]{2})Z$/\1 \2:\3:\4/' <<< "$stem")" +%s)
rpo_h=$(( ($(date +%s) - taken) / 3600 ))
status=0
if [ "$rto" -le "$rto_target" ]; then echo "PASS  RTO ${rto}s (target ${rto_target}s)"
else echo "WARN  RTO ${rto}s is over the ${rto_target}s target"; status=1; fi
if [ "$rpo_h" -lt "$rpo_target_h" ]; then echo "PASS  RPO: backup is ${rpo_h}h old (target under ${rpo_target_h}h)"
else echo "WARN  RPO: newest backup is ${rpo_h}h old, target is under ${rpo_target_h}h"; status=1; fi

if [ "$target" = "${db}_drill" ] && [ "$keep" -ne 1 ]; then
  dropdb "$target"
fi

[ "$status" -eq 0 ] && echo "OK - restore drill passed" || echo "WARNING - restore verified, but a target was missed"
exit "$status"
