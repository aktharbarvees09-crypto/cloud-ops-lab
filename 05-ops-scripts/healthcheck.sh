#!/usr/bin/env bash
# healthcheck.sh - quick Linux host health check with Nagios-style exit codes.
#
# Checks load average, memory, disk space and inodes, systemd services and
# TLS certificate expiry. Exit code: 0 = OK, 1 = WARNING, 2 = CRITICAL, 3 = usage error.
#
# Examples:
#   ./healthcheck.sh
#   ./healthcheck.sh -s sshd,nginx,chronyd -c localhost:8443,example.com
#   ./healthcheck.sh -j | jq .            # JSON lines, e.g. for a log pipeline
#   */5 * * * * /opt/ops/healthcheck.sh -s nginx >> /var/log/healthcheck.log 2>&1

set -uo pipefail

DISK_WARN=80
DISK_CRIT=90
MEM_WARN=90
LOAD_FACTOR=1.5
SERVICES=""
ENDPOINTS=""
CERT_WARN_DAYS=21
JSON=0
STATUS=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

  -d PCT     disk/inode usage warning threshold (default ${DISK_WARN})
  -D PCT     disk/inode usage critical threshold (default ${DISK_CRIT})
  -m PCT     memory usage warning threshold (default ${MEM_WARN})
  -l FACTOR  warn when 1-min load > CPU cores x FACTOR (default ${LOAD_FACTOR})
  -s LIST    comma-separated systemd services that must be active
  -c LIST    comma-separated host[:port] TLS endpoints to check (port defaults to 443)
  -C DAYS    warn when a certificate expires within DAYS (default ${CERT_WARN_DAYS})
  -j         output JSON lines instead of text
  -h         show this help
EOF
}

is_number() { [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]]; }

while getopts ":d:D:m:l:s:c:C:jh" opt; do
  case "$opt" in
    d) DISK_WARN=$OPTARG ;;
    D) DISK_CRIT=$OPTARG ;;
    m) MEM_WARN=$OPTARG ;;
    l) LOAD_FACTOR=$OPTARG ;;
    s) SERVICES=$OPTARG ;;
    c) ENDPOINTS=$OPTARG ;;
    C) CERT_WARN_DAYS=$OPTARG ;;
    j) JSON=1 ;;
    h) usage; exit 0 ;;
    :) echo "Option -$OPTARG needs a value" >&2; exit 3 ;;
    *) echo "Unknown option: -$OPTARG" >&2; usage >&2; exit 3 ;;
  esac
done

for value in "$DISK_WARN" "$DISK_CRIT" "$MEM_WARN" "$CERT_WARN_DAYS"; do
  [[ "$value" =~ ^[0-9]+$ ]] || { echo "Thresholds must be whole numbers, got '$value'" >&2; exit 3; }
done
is_number "$LOAD_FACTOR" || { echo "Load factor must be a number, got '$LOAD_FACTOR'" >&2; exit 3; }

# report LEVEL CHECK DETAIL
report() {
  local level=$1 check=$2 detail=$3
  case "$level" in
    WARN) if (( STATUS < 1 )); then STATUS=1; fi ;;
    CRIT) STATUS=2 ;;
  esac
  if (( JSON )); then
    printf '{"host":"%s","level":"%s","check":"%s","detail":"%s"}\n' \
      "$HOSTNAME" "$level" "${check//\"/\\\"}" "${detail//\"/\\\"}"
  else
    printf '%-5s %-24s %s\n' "$level" "$check" "$detail"
  fi
}

check_load() {
  local cores load1 limit
  cores=$(nproc 2>/dev/null || echo 1)
  read -r load1 _ < /proc/loadavg
  limit=$(awk -v c="$cores" -v f="$LOAD_FACTOR" 'BEGIN { printf "%.2f", c * f }')
  if awk -v l="$load1" -v m="$limit" 'BEGIN { exit !(l > m) }'; then
    report WARN load "1-min load ${load1} > ${limit} (${cores} cores x ${LOAD_FACTOR})"
  else
    report OK load "1-min load ${load1} on ${cores} cores"
  fi
}

check_memory() {
  local total avail used_pct
  total=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
  avail=$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)
  if [[ -z "$total" || -z "$avail" || "$total" -eq 0 ]]; then
    report WARN memory "could not read /proc/meminfo"
    return
  fi
  used_pct=$(( (total - avail) * 100 / total ))
  if (( used_pct >= MEM_WARN )); then
    report WARN memory "${used_pct}% used (warn ${MEM_WARN}%)"
  else
    report OK memory "${used_pct}% used"
  fi
}

# check_usage LABEL DF_FLAGS  -> evaluates the "Use%" column of df -P output
check_usage() {
  local label=$1 flags=$2 pct mount
  while read -r _ _ _ _ pct mount; do
    pct=${pct%\%}
    [[ "$pct" =~ ^[0-9]+$ ]] || continue
    if (( pct >= DISK_CRIT )); then
      report CRIT "${label} ${mount}" "${pct}% used (crit ${DISK_CRIT}%)"
    elif (( pct >= DISK_WARN )); then
      report WARN "${label} ${mount}" "${pct}% used (warn ${DISK_WARN}%)"
    else
      report OK "${label} ${mount}" "${pct}% used"
    fi
  done < <(df "$flags" -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null | tail -n +2)
}

check_services() {
  [[ -z "$SERVICES" ]] && return
  if ! command -v systemctl >/dev/null 2>&1; then
    report WARN services "systemctl not found, cannot check: ${SERVICES}"
    return
  fi
  local svc state svcs
  IFS=',' read -r -a svcs <<< "$SERVICES"
  for svc in "${svcs[@]}"; do
    state=$(systemctl is-active "$svc" 2>/dev/null)
    if [[ "$state" == "active" ]]; then
      report OK "service ${svc}" "active"
    else
      report CRIT "service ${svc}" "${state:-unknown}"
    fi
  done
}

check_certs() {
  [[ -z "$ENDPOINTS" ]] && return
  local ep host port enddate end_epoch now days eps
  now=$(date +%s)
  IFS=',' read -r -a eps <<< "$ENDPOINTS"
  for ep in "${eps[@]}"; do
    host=${ep%:*}
    port=${ep##*:}
    [[ "$host" == "$port" ]] && port=443
    enddate=$(echo | timeout 10 openssl s_client -connect "${host}:${port}" -servername "$host" 2>/dev/null \
      | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
    if [[ -z "$enddate" ]]; then
      report CRIT "cert ${host}:${port}" "could not read certificate"
      continue
    fi
    if ! end_epoch=$(date -d "$enddate" +%s 2>/dev/null); then
      report WARN "cert ${host}:${port}" "could not parse expiry date '${enddate}'"
      continue
    fi
    days=$(( (end_epoch - now) / 86400 ))
    if (( end_epoch < now )); then
      report CRIT "cert ${host}:${port}" "EXPIRED on ${enddate}"
    elif (( days < 7 )); then
      report CRIT "cert ${host}:${port}" "expires in ${days} days (${enddate})"
    elif (( days < CERT_WARN_DAYS )); then
      report WARN "cert ${host}:${port}" "expires in ${days} days (${enddate})"
    else
      report OK "cert ${host}:${port}" "valid for ${days} more days"
    fi
  done
}

main() {
  if (( ! JSON )); then
    echo "Health check for ${HOSTNAME} at $(date '+%Y-%m-%d %H:%M:%S %Z')"
  fi
  check_load
  check_memory
  check_usage disk -P
  check_usage inodes -Pi
  check_services
  check_certs
  if (( ! JSON )); then
    case "$STATUS" in
      0) echo "RESULT: OK" ;;
      1) echo "RESULT: WARNING" ;;
      *) echo "RESULT: CRITICAL" ;;
    esac
  fi
  exit "$STATUS"
}

main
