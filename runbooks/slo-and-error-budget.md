# SLO and error budget: demo app

## Definitions

| Term | Value in this lab |
|---|---|
| **SLI** (what we measure) | Share of requests to `/` that do not return a 5xx status |
| **SLO** (the target) | 99.5% over a rolling 30 days |
| **Error budget** | 0.5% of requests may fail, about 3.6 hours of total outage per 30 days |
| **Burn rate** | How fast the budget is being spent. 1 = exactly on budget, 10 = the month's budget gone in 3 days |

Recording rules live in [`01-observability-stack/prometheus/rules/slo.yml`](../01-observability-stack/prometheus/rules/slo.yml):

```promql
sli:demo_app_errors:ratio_rate5m   = 5xx requests / all requests over 5m
sli:demo_app_errors:ratio_rate30m  ... 30m
sli:demo_app_errors:ratio_rate1h   ... 1h
sli:demo_app_errors:ratio_rate6h   ... 6h
```

## Why multi-window, multi-burn-rate alerts

A simple "error rate > 0.5% for 5 minutes" alert pages too often for short blips and too late for slow leaks. This lab follows the approach in the Google SRE Workbook:

| Alert | Long window | Short window | Burn rate | Budget spent when it fires | Action |
|---|---|---|---|---|---|
| Fast burn | 1h | 5m | 14.4 | 2% of the 30-day budget in 1 hour | Page |
| Slow burn | 6h | 30m | 6 | 5% of the 30-day budget in 6 hours | Ticket |

- The **long window** makes sure the problem is significant.
- The **short window** makes the alert stop quickly once the problem is fixed.

Threshold = burn rate × budget, e.g. 14.4 × 0.005 = 0.072, so a 7.2% error ratio.

## Error budget policy (example)

- **Budget left > 50%:** release normally.
- **Budget left 25–50%:** releases need a rollback plan, and reliability fixes come first.
- **Budget exhausted:** freeze feature releases except fixes until the rolling window recovers, and write a review.
