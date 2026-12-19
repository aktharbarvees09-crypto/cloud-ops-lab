# Runbook: service or scrape target down

**Alerts:** `TargetDown` (critical), `NginxDown` (critical), Kubernetes pods not Ready.

**Impact:** depends on the target. If it is the app or Nginx, users get errors or timeouts.

## 1. Confirm

Is it really down, or is only the monitoring path broken?

```bash
curl -sk -o /dev/null -w '%{http_code} %{time_total}s\n' https://localhost:8443/
curl -s localhost:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.health) \(.lastError)"'
```

## 2. Diagnose

**Docker Compose (Lab 01)**

```bash
docker compose ps                      # state and health
docker compose logs --tail=100 app     # why did it stop?
docker inspect --format '{{.State.ExitCode}} {{.State.OOMKilled}}' cloud-ops-lab-app-1
```

**systemd host**

```bash
systemctl status nginx
journalctl -u nginx --since "30 min ago" --no-pager
sudo nginx -t                          # config error after a change?
ss -ltnp | grep -E ':80|:443'          # is anything listening?
```

**Kubernetes (Lab 02)**

```bash
kubectl -n cloud-ops-lab get pods -o wide
kubectl -n cloud-ops-lab describe pod <pod>      # Events: probes, image pulls, OOMKilled, scheduling
kubectl -n cloud-ops-lab logs <pod> --previous
kubectl -n cloud-ops-lab get endpoints demo-app  # empty = no Ready pods behind the Service
```

Common causes: a bad deploy or config change, an expired certificate, out of memory (OOMKilled), a full disk (see [disk-full.md](disk-full.md)), a dependency down.

## 3. Fix

| Cause | Fix |
|---|---|
| Recent release broke it | Roll back first, investigate after: `kubectl rollout undo deployment/demo-app`, or redeploy the previous image tag |
| Config error | Revert the change; for Nginx, `nginx -t` before every reload |
| Crashed process | `docker compose up -d app` / `systemctl restart <svc>`, then find out why it crashed |
| OOMKilled | Raise the memory limit only after checking for a leak; watch memory in Grafana |
| Certificate expired | Renew (`certbot renew` or regenerate in the lab), reload Nginx |

## 4. Verify

- The endpoint returns 200 and the target is UP in Prometheus → Status → Targets.
- The alert resolves in Alertmanager.
- Error rate and latency on the Grafana dashboard are back to normal.

## 5. Record

Note the timeline (detected, acknowledged, mitigated, resolved) and write a [post-incident review](post-incident-review-template.md).
