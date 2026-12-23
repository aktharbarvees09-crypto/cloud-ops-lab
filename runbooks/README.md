# Runbooks

Step-by-step responses for the alerts in this lab. Each runbook follows the same order: **confirm → contain → diagnose → fix → verify → record**.

| Runbook | Alerts |
|---|---|
| [disk-full.md](disk-full.md) | `HostDiskSpaceLow`, `HostDiskSpaceCritical`, `HostDiskWillFillIn4Hours`, patching pre-check failure |
| [service-down.md](service-down.md) | `TargetDown`, `NginxDown`, Kubernetes pods not ready |
| [high-error-rate-slo-burn.md](high-error-rate-slo-burn.md) | `DemoAppErrorBudgetFastBurn`, `DemoAppErrorBudgetSlowBurn`, `AppHighLatencyP95` |
| [gpu-unhealthy.md](gpu-unhealthy.md) | `GpuQueryFailing`, `GpuMissing`, `GpuEccUncorrectedErrors`, `GpuTemperatureHigh`, `GpuTemperatureCritical`, `GpuMemoryNearlyFull`, `GpuExporterDown`, `GpuIdle` |
| [slo-and-error-budget.md](slo-and-error-budget.md) | Reference: how the SLO and burn-rate alerts are defined |
| [post-incident-review-template.md](post-incident-review-template.md) | Blameless review after any page |

## Severity

| Severity | Meaning | Response |
|---|---|---|
| critical | Users are affected now, or will be within minutes | Page on-call, acknowledge within 5 minutes |
| warning | Something needs attention within working hours | Ticket, handle the same day |
| info | Worth knowing, no action needed now (for example an idle paid GPU) | Review on the dashboard or in a weekly cost check |
