# Runbook: error budget burning / high error rate / high latency

**Alerts:** `DemoAppErrorBudgetFastBurn` (critical, page), `DemoAppErrorBudgetSlowBurn` (warning, ticket), `AppHighLatencyP95` (warning).

**What the alert means:** the share of failed (5xx) requests is high enough that, if it continues, the service will use up its monthly error budget early. See [slo-and-error-budget.md](slo-and-error-budget.md).

- **Fast burn** (>14.4× budget rate over 1h and 5m): about 2% of the month's budget gone in an hour. Act now.
- **Slow burn** (>6× over 6h and 30m): a steady leak. Fix it today.

## 1. Confirm and size it

Prometheus queries:

```promql
sli:demo_app_errors:ratio_rate5m                                     # current error ratio
sum by (code) (rate(http_requests_total{job="app",path="/"}[5m]))     # which status codes
histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{job="app",path="/"}[5m])))
```

In Grafana, the **Cloud Ops Lab** dashboard shows availability, budget remaining and burn rate together.

## 2. What changed?

Most incidents follow a change. In order, check:

1. Recent deploys: `kubectl -n cloud-ops-lab rollout history deployment/demo-app`, or `docker compose ps` image tags.
2. Config changes: ConfigMap, environment (in the lab, `ERROR_RATE` and `LATENCY_MS`).
3. Infrastructure: nodes, disk, CPU and memory on the dashboard.
4. Dependencies: is something the app calls slow or failing?

## 3. Mitigate first

Restore service, then find the root cause.

```bash
# Kubernetes: roll back the last release
kubectl -n cloud-ops-lab rollout undo deployment/demo-app

# Lab 01: remove the injected fault
ERROR_RATE=0 LATENCY_MS=0 docker compose up -d app
```

If the cause is load rather than a bad change, scale out (`kubectl scale deployment/demo-app --replicas=6`) and check the HPA.

## 4. Verify

- `sli:demo_app_errors:ratio_rate5m` is back below 0.005 (0.5%).
- The burn-rate alert resolves. The 1h window takes a while to clear, which is expected.
- p95 latency is back under 500 ms.

## 5. Record and protect the budget

- Write a [post-incident review](post-incident-review-template.md) with how much budget was spent.
- If the budget for the period is used up, agree with the team to pause risky releases and prioritise reliability work until it recovers.
