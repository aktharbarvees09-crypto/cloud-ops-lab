#!/usr/bin/env bash
# dr_test.sh - end-to-end disaster recovery test against a real PostgreSQL server (PG* variables).
# Seeds a database, backs it up while it is being written to, runs restore drills, loses the database,
# recovers it, and proves that damaged, tampered or wrongly decrypted backups are caught.
set -euo pipefail

lab=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
backups="$work/backups"
failures=0

step() { echo; echo "### $*"; }
expect_exit() {
  local want=$1; shift
  local got=0
  "$@" > "$work/out.txt" 2>&1 || got=$?
  sed 's/^/    /' "$work/out.txt"
  if [ "$got" -eq "$want" ]; then echo "  ok: exit $got as expected"
  else echo "  NOT OK: expected exit $want, got $got"; failures=$((failures + 1)); fi
}
check() {
  local desc=$1; shift
  if "$@"; then echo "  ok: $desc"; else echo "  NOT OK: $desc"; failures=$((failures + 1)); fi
}
expect_output() {
  if grep -q -- "$1" "$work/out.txt"; then echo "  ok: output mentions '$1'"
  else echo "  NOT OK: output does not mention '$1'"; failures=$((failures + 1)); fi
}

step "Seed the bank database"
dropdb --if-exists --force bank
dropdb --if-exists --force bank_drill
createdb bank
psql -X -q -v ON_ERROR_STOP=1 -d bank -f "$lab/tests/seed.sql"
psql -X -At -d bank -c "SELECT 'payments: ' || count(*) FROM payments"

step "Back up while payments are still being written (the snapshot keeps the backup consistent)"
( for i in $(seq 1 200); do psql -X -q -d bank -c "INSERT INTO payments (account_id, amount, reference, paid_at)
    VALUES (1, 10.00, 'LIVE-$i', now())" 2> /dev/null || true; done ) &
writer=$!
expect_exit 0 "$lab/backup.sh" -d bank -o "$backups"
wait "$writer"
expect_exit 0 "$lab/restore_drill.sh" -d bank -o "$backups"
expect_output "PASS  checksum matches"
expect_output "tables and .* rows match the manifest"
left=$(psql -X -At -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = 'bank_drill'")
check "the drill database was cleaned up" test "$left" = 0

step "Disaster: the bank database is lost"
live_rows=$(psql -X -At -d bank -c "SELECT count(*) FROM payments")
dropdb --force bank
expect_exit 3 "$lab/restore_drill.sh" -d bank -o "$backups" -t bank    # refuses without -f
expect_exit 0 "$lab/restore_drill.sh" -d bank -o "$backups" -t bank -f
restored_rows=$(psql -X -At -d bank -c "SELECT count(*) FROM payments")
echo "  payments at the end: $live_rows live, $restored_rows restored (rows written after the backup are the RPO loss)"
check "recovered to the backup point" test "$restored_rows" -ge 20000 -a "$restored_rows" -le "$live_rows"

step "Encrypted backup: restores with the passphrase, fails without it or with the wrong one"
printf 'correct horse battery staple\n' > "$work/pass"
printf 'wrong passphrase\n' > "$work/wrong"
sleep 1
expect_exit 0 "$lab/backup.sh" -d bank -o "$backups" -p "$work/pass"
expect_output "encrypted: yes"
enc=$(find "$backups" -name '*.dump.enc' | sort | tail -n 1)
check "the file on disk is ciphertext" test "$(head -c 6 "$enc")" = "Salted"
expect_exit 0 "$lab/restore_drill.sh" -b "$enc" -p "$work/pass"
expect_exit 2 "$lab/restore_drill.sh" -b "$enc"
expect_exit 2 "$lab/restore_drill.sh" -b "$enc" -p "$work/wrong"
expect_output "decryption failed"

step "A damaged backup is caught by the checksum"
plain=$(find "$backups" -name '*.dump' | sort | tail -n 1)
cp "$plain" "$work/keep.dump"
printf '\x00' | dd of="$plain" bs=1 seek=2000 count=1 conv=notrunc 2> /dev/null
expect_exit 2 "$lab/restore_drill.sh" -b "$plain"
expect_output "checksum mismatch"
cp "$work/keep.dump" "$plain"

step "A backup that does not match its manifest is caught by the data comparison"
stem=$(basename "$plain"); stem=${stem%%.dump*}
cp "$backups/$stem.manifest" "$work/keep.manifest"
sed -i '1s/|[0-9]*|/|999999|/' "$backups/$stem.manifest"
expect_exit 2 "$lab/restore_drill.sh" -b "$plain"
expect_output "does not match the backup manifest"
cp "$work/keep.manifest" "$backups/$stem.manifest"

step "Missed targets give a warning (exit 1), not a pass"
expect_exit 1 "$lab/restore_drill.sh" -b "$plain" -a 0
expect_output "WARN  RPO"

step "Retention keeps only the newest backups"
for _ in 1 2 3; do sleep 1; "$lab/backup.sh" -d bank -o "$backups" -k 2 > /dev/null; done
count=$(find "$backups" -name 'bank-*.dump*' ! -name '*.sha256' | wc -l)
manifests=$(find "$backups" -name 'bank-*.manifest' | wc -l)
if [ "$count" -eq 2 ] && [ "$manifests" -eq 2 ]; then echo "  ok: 2 backups and 2 manifests kept"
else echo "  NOT OK: $count backups and $manifests manifests kept"; failures=$((failures + 1)); fi

echo
if [ "$failures" -eq 0 ]; then echo "ALL DR TESTS PASSED"; else echo "$failures DR TEST(S) FAILED"; exit 1; fi
