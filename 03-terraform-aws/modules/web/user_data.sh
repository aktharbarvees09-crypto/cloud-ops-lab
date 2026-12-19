#!/bin/bash
# Bootstraps the lab web server on Amazon Linux 2023.
set -euo pipefail

dnf -y update --security
dnf -y install nginx

# Read instance metadata with IMDSv2 (session token required)
TOKEN=$(curl -sS -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
INSTANCE_ID=$(curl -sS -H "X-aws-ec2-metadata-token: ${TOKEN}" \
  http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -sS -H "X-aws-ec2-metadata-token: ${TOKEN}" \
  http://169.254.169.254/latest/meta-data/placement/availability-zone)

cat > /usr/share/nginx/html/index.html <<EOF
<!doctype html>
<html><head><title>cloud-ops-lab</title></head>
<body>
  <h1>cloud-ops-lab web server</h1>
  <p>Instance: ${INSTANCE_ID}</p>
  <p>Availability zone: ${AZ}</p>
</body></html>
EOF

cat > /etc/nginx/default.d/health.conf <<'EOF'
location = /healthz {
    access_log off;
    default_type text/plain;
    return 200 "ok\n";
}
EOF

nginx -t
systemctl enable --now nginx
