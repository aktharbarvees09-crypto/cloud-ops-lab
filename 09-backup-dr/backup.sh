#!/usr/bin/env bash
# backup.sh - consistent PostgreSQL backup with a SHA-256 checksum, a data manifest and optional encryption.
#
#   ./backup.sh -d bank                          # backups/bank-<UTC time>.dump (+ .sha256, .manifest)
#   ./backup.sh -d bank -p /etc/backup/passfile  # encrypted with AES-256 (.dump.enc)
#   ./backup.sh -d bank -k 14                    # keep the newest 14 backups of this database
#
# Connection settings come from the usual PG* variables (PGHOST, PGPORT, PGUSER, PGPASSWORD or ~/.pgpass).
# Exit codes: 0 backup written, 2 backup failed, 3 usage error.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
db=${PGDATABASE:-}
out=./backups
keep=7
passfile=""

usage() { sed -n '2,10p' "$0"; }
while getopts "d:o:k:p:h" opt; do
  case $opt in
    d) db=$OPTARG ;;
    o) out=$OPTARG ;;
    k) keep=$OPTARG ;;
    p) passfile=$OPTARG ;;
    h) usage; exit 0 ;;
    *) usage; exit 3 ;;
  esac
done
[ -n "$db" ] || { echo "UNKNOWN - no database given (-d or PGDATABASE)"; exit 3; }
[[ $keep =~ ^[1-9][0-9]*$ ]] || { echo "UNKNOWN - -k must be a positive number"; exit 3; }
[ -z "$passfile" ] || [ -r "$passfile" ] || { echo "UNKNOWN - cannot read passphrase file $passfile"; exit 3; }

mkdir -p "$out"
chmod 700 "$out"
umask 077
stamp=$(date -u +%Y%m%dT%H%M%SZ)
base="$out/${db}-${stamp}"
started=$(date +%s)
fail() { echo "FAILED - $*"; rm -f "$base".*; exit 2; }

# One read-only REPEATABLE READ transaction stays open while pg_dump runs with its exported snapshot,
# so the manifest and the dump describe exactly the same data even if the database is busy.
coproc PSQL { psql -X -q -A -t -F '|' -v ON_ERROR_STOP=1 -d "$db" 2>&1; }
sql() {
  printf '%s\n\\echo __END__\n' "$1" >&"${PSQL[1]}"
  local line
  while IFS= read -r line <&"${PSQL[0]}"; do
    [ "$line" = "__END__" ] && return 0
    printf '%s\n' "$line"
  done
  return 1  # psql exited: the error is in what was printed
}

snapshot=$(sql "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();") \
  || fail "could not start the backup transaction: $snapshot"
[[ $snapshot =~ ^[0-9A-F-]+$ ]] || fail "could not export a snapshot: $snapshot"

sql "\\i $here/manifest.sql" > "$base.manifest" || fail "manifest query failed: $(cat "$base.manifest")"
tables=$(wc -l < "$base.manifest")

pg_dump -Fc -Z 6 --snapshot="$snapshot" -d "$db" -f "$base.dump" || fail "pg_dump failed"
sql "COMMIT;" > /dev/null || true
printf '\\q\n' >&"${PSQL[1]}"
wait "$PSQL_PID" 2> /dev/null || true

file="$base.dump"
if [ -n "$passfile" ]; then
  openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -in "$file" -out "$file.enc" -pass "file:$passfile" \
    || fail "encryption failed"
  rm -f "$file"
  file="$file.enc"
fi

(cd "$out" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256")
bytes=$(stat -c %s "$file")
seconds=$(( $(date +%s) - started ))

# Retention: keep the newest $keep backups of this database, with their checksum and manifest files.
mapfile -t old < <(find "$out" -maxdepth 1 -name "${db}-*.dump*" ! -name '*.sha256' -printf '%f\n' | sort -r | tail -n +"$((keep + 1))")
for f in "${old[@]}"; do
  stem=${f%%.dump*}
  rm -f "$out/$f" "$out/$f.sha256" "$out/$stem.manifest"
done

echo "OK - $(basename "$file") written: $tables tables, $((bytes / 1024)) KiB, ${seconds}s, encrypted: $([ -n "$passfile" ] && echo yes || echo no), removed ${#old[@]} old backup(s)"
