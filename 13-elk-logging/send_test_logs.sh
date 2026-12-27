#!/usr/bin/env bash
# send_test_logs.sh - generate web traffic and Linux log lines for the lab.
#   ./send_test_logs.sh normal   # 50 good requests, 5 not found, 3 failed SSH logins, 1 accepted login, 1 cron line
#   ./send_test_logs.sh spike    # 30 server errors in a few seconds: trips the error-spike alert
#   ./send_test_logs.sh bad      # 1 line that matches no pattern: it lands in unparsed-*, it is not lost
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
nginx=${NGINX_URL:-http://localhost:8080}
authlog="$here/logs/linux/auth.log"
mkdir -p "$(dirname "$authlog")"

get() { curl -s -o /dev/null -A "lab13-test/1.0" "$nginx$1"; }
syslog() { echo "$(LC_ALL=C TZ=UTC date '+%b %e %H:%M:%S') $1" >> "$authlog"; }

case ${1:-} in
  normal)
    for _ in $(seq 1 25); do get /; get /api/orders; done
    for p in /admin /wp-login.php /old-page /.env /backup.zip; do get "$p"; done
    syslog "web-01 sshd[2101]: Failed password for invalid user admin from 203.0.113.7 port 52122 ssh2"
    syslog "web-01 sshd[2101]: Failed password for invalid user admin from 203.0.113.7 port 52130 ssh2"
    syslog "web-01 sshd[2140]: Failed password for root from 198.51.100.23 port 40022 ssh2"
    syslog "web-01 sshd[2201]: Accepted publickey for deploy from 192.0.2.10 port 61000 ssh2"
    syslog "web-01 CRON[2300]: (root) CMD (/usr/local/bin/backup.sh)"
    echo "sent 55 web requests (50 OK, 5 not found) and 5 Linux log lines"
    ;;
  spike)
    for _ in $(seq 1 30); do get /api/fail; done
    echo "sent 30 server errors"
    ;;
  bad)
    echo "this line is not in syslog format" >> "$authlog"
    echo "wrote 1 line that matches no pattern"
    ;;
  *) sed -n '2,5p' "$0"; exit 3 ;;
esac
