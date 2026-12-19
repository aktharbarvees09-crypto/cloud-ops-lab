# Lab 01 – Observability stack with SLOs

A local copy of a typical production monitoring setup, running in Docker Compose.

```
            HTTPS :8443
 client ───────────────▶ Nginx (TLS, reverse proxy) ───▶ demo app (/ /healthz /metrics)
                             │ stub_status                     │
                             ▼                                 │
                      nginx-exporter                           │
                             │                                 │
 node-exporter ──────────────┼──────────── scrape ─────────────┘
                             ▼
                        Prometheus ──(alert rules, SLO rules)──▶ Alertmanager
                             │
                             ▼
                          Grafana (provisioned datasource + dashboard)
```

## What it shows

| Skill | Where |
|---|---|
| Nginx reverse proxy, TLS termination, HTTP→HTTPS redirect, security headers | `nginx/nginx.conf` |
| Prometheus scrape config and alert rules (target down, disk full, disk fill prediction, CPU, memory, latency) | `prometheus/` |
| SLIs, SLOs, error budgets, multi-window burn-rate alerts | `prometheus/rules/slo.yml` |
| Alert routing, severity-based escalation, inhibition | `alertmanager/alertmanager.yml` |
| Grafana dashboards as code | `grafana/` |
| Containerised service with health check, non-root user | `app/` |

## Run it

Needs Docker with the Compose plugin.

```bash
cd 01-observability-stack
./nginx/gen-certs.sh                 # self-signed cert for localhost
docker compose up -d --build
docker compose ps                    # everything should be "running" / "healthy"
```

| UI | URL |
|---|---|
| App through Nginx | https://localhost:8443 (accept the self-signed cert warning) |
| Prometheus | http://localhost:9090 (Status → Targets: all should be UP) |
| Alertmanager | http://localhost:9093 |
| Grafana | http://localhost:3000 (user `admin`, password from `GRAFANA_ADMIN_PASSWORD`, default `change-me`) |

Generate some traffic so the graphs have data:

```bash
for i in $(seq 1 600); do curl -sk -o /dev/null https://localhost:8443/; sleep 0.2; done
```

Stop everything with `docker compose down` (add `-v` to delete stored metrics).

## Exercises (break it, detect it, fix it)

Each exercise has an alert and a runbook in [`../runbooks`](../runbooks).

1. **Service down.** `docker compose stop app`. Within about 1 minute `TargetDown` fires in Prometheus → Alerts and appears in Alertmanager. Follow `runbooks/service-down.md`, then `docker compose start app`.
2. **Error budget burn.** Restart the app with injected failures, then send traffic:
   ```bash
   ERROR_RATE=0.2 docker compose up -d app
   ```
   Watch *Error budget remaining* fall in Grafana and `DemoAppErrorBudgetFastBurn` go pending, then firing. Roll back with `ERROR_RATE=0 docker compose up -d app`.
3. **Slow responses.** `LATENCY_MS=800 docker compose up -d app` and watch p95 latency, then `AppHighLatencyP95`.
4. **Disk filling up.** On a disposable Linux VM (not your laptop), fill a filesystem with `fallocate -l <size> /tmp/fill.img` and watch `HostDiskSpaceLow` and `HostDiskWillFillIn4Hours`. Clean up with `rm /tmp/fill.img`, following `runbooks/disk-full.md`.
5. **Nginx down.** `docker compose stop nginx` and see `NginxDown` and the exporter's `nginx_up` metric drop to 0.

## Notes

- On Docker Desktop (Mac/Windows), node-exporter reports on Docker's Linux VM, not on your laptop. That is expected.
- In production you would use a real certificate, for example from Let's Encrypt with `certbot --nginx -d your.domain`, not the self-signed one.
- Secrets such as Slack webhooks or SMTP passwords belong in files mounted at runtime, never in git. See the commented examples in `alertmanager.yml`.
