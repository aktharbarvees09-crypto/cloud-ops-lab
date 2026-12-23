# Lab 07 – GPU health check and monitoring

Health checks, metrics, alerts and a dashboard for NVIDIA GPUs, built on `nvidia-smi`.

**Why:** GPU servers are expensive and fail in their own ways. A GPU can overheat and throttle, run out of memory, drop off the PCIe bus, or return wrong results after an uncorrected memory (ECC) error, while the host still looks healthy to normal CPU, disk and memory monitoring.

## What's inside

| File | What it does |
|---|---|
| [`gpu_check.py`](gpu_check.py) | Health check with Nagios-style exit codes, and a Prometheus exporter (`--serve`). Standard library only; Linux and Windows |
| [`prometheus/rules/gpu-alerts.yml`](prometheus/rules/gpu-alerts.yml) | 8 alerts: driver not answering, GPU missing, ECC errors, temperature, memory, exporter down, idle GPU |
| [`prometheus/tests/gpu-alerts.test.yml`](prometheus/tests/gpu-alerts.test.yml) | `promtool` unit tests: each alert is fed synthetic data and must fire (or stay quiet) at the right time |
| [`grafana/dashboards/gpu-monitoring.json`](grafana/dashboards/gpu-monitoring.json) | Dashboard: health, temperature, utilisation, memory, power |
| [`docker-compose.yml`](docker-compose.yml) | Prometheus (port 9091) and Grafana (port 3001), so Lab 01 can run at the same time |
| [`tests/`](tests/) | pytest suite, and a fake `nvidia-smi` so everything can be tested without a GPU |
| [Runbook](../runbooks/gpu-unhealthy.md) | What to do for each alert, including common Xid error codes |

```
nvidia-smi ──> gpu_check.py --serve :9835 ──> Prometheus :9091 ──> alerts
                     │                              └──> Grafana :3001
                     └── check mode: exit 0/1/2/3 for cron, Nagios, Zabbix
```

## Check mode

```bash
python3 gpu_check.py                    # every GPU
python3 gpu_check.py --expect-gpus 4    # CRITICAL if a GPU has dropped off the bus
python3 gpu_check.py --json
```

```
GPU OK - 1 GPU(s) checked
OK GPU 0 NVIDIA GeForce RTX 3070 Laptop GPU: 65C, util 2%, mem 1046/8192 MiB, power 26.6W, driver 610.60
```

| Exit code | Meaning |
|---|---|
| 0 | OK |
| 1 | WARNING: 80 °C or more, or memory 90% or more used |
| 2 | CRITICAL: 90 °C or more, memory 98% or more, uncorrected ECC errors, fewer GPUs than expected, or `nvidia-smi` failing (driver crashed or not loaded) |
| 3 | UNKNOWN: `nvidia-smi` is not installed, or its output could not be read |

Thresholds can be changed with `--temp-warn`, `--temp-crit`, `--mem-warn` and `--mem-crit`. Values a GPU does not report (laptops and gaming cards have no ECC, and some report no power draw) are shown as `n/a` and skipped, not treated as errors.

## Monitoring mode

```bash
python3 gpu_check.py --serve 9835 --listen 0.0.0.0    # metrics at http://localhost:9835/metrics
docker compose up -d                                  # Prometheus: http://localhost:9091  Grafana: http://localhost:3001
```

Grafana's login is `admin` with the password in `GRAFANA_ADMIN_PASSWORD` (default `change-me`). The dashboard is under **Cloud Ops Lab → GPU monitoring**.

The exporter runs on the GPU host itself, not in a container, so the same command works on a Linux server and on a Windows laptop. `--listen 0.0.0.0` is only needed when Prometheus runs in a container; the default `127.0.0.1` keeps the metrics private to the machine.

| Metric | Meaning |
|---|---|
| `gpu_up` | 1 if `nvidia-smi` answered on this scrape |
| `gpu_count`, `gpu_expected_count` | GPUs visible, and how many there should be (`--expect-gpus`) |
| `gpu_temperature_celsius` | Core temperature |
| `gpu_utilization_ratio` | Share of time busy, 0 to 1 |
| `gpu_memory_used_bytes`, `gpu_memory_total_bytes` | GPU memory |
| `gpu_power_draw_watts`, `gpu_power_limit_watts` | Power |
| `gpu_ecc_uncorrected_errors` | Uncorrected ECC errors since the driver loaded (data-centre GPUs) |
| `gpu_health_status` | 0 OK, 1 WARNING, 2 CRITICAL, using the check-mode thresholds |

Per-GPU metrics carry `gpu`, `name` and `uuid` labels. The UUID stays the same when GPU numbering changes after a reboot, so it is the label to use in hardware tickets.

## Alerts

| Alert | Fires when | Severity |
|---|---|---|
| `GpuQueryFailing` | `nvidia-smi` fails for 2 minutes | critical |
| `GpuMissing` | fewer GPUs than expected for 1 minute | critical |
| `GpuEccUncorrectedErrors` | any uncorrected ECC error | critical |
| `GpuTemperatureCritical` | 90 °C or more for 2 minutes | critical |
| `GpuTemperatureHigh` | 80 °C or more for 5 minutes | warning |
| `GpuMemoryNearlyFull` | memory 95% or more used for 10 minutes | warning |
| `GpuExporterDown` | Prometheus cannot scrape the exporter for 2 minutes | warning |
| `GpuIdle` | average utilisation under 5% for over an hour | info (cost) |

## Try it without a GPU

`tests/fake_nvidia_smi.py` prints what `nvidia-smi` would. Point the check at it:

```bash
python3 gpu_check.py --nvidia-smi tests/fake_nvidia_smi.py
FAKE_GPU_TEMP=95 python3 gpu_check.py --nvidia-smi tests/fake_nvidia_smi.py; echo "exit $?"   # CRITICAL, exit 2
```

## Break it / fix it

Start the exporter against the fake GPU, then `docker compose up -d` and open Prometheus at http://localhost:9091/alerts. Restart the exporter with a different setting for each exercise:

| Exercise | Start the exporter with | Expect |
|---|---|---|
| Overheating | `FAKE_GPU_TEMP=95 python3 gpu_check.py --serve 9835 --listen 0.0.0.0 --nvidia-smi tests/fake_nvidia_smi.py` | `GpuTemperatureCritical` pending, then firing after 2 minutes |
| Driver crash | `FAKE_NVIDIA_SMI_EXIT=9 python3 gpu_check.py --serve ...` (same options) | `gpu_up` drops to 0, then `GpuQueryFailing` |
| GPU off the bus | add `--expect-gpus 2` | `GpuMissing` after 1 minute |
| Exporter stopped | stop the exporter with Ctrl+C | `GpuExporterDown` after 2 minutes |

On a real GPU, put it under load (for example the model from [Lab 06](../06-llm-log-summarizer/)) and watch utilisation, memory and temperature rise on the dashboard.

## Tested

- **Real GPU:** check mode on my laptop (Windows, PowerShell 5.1, NVIDIA GeForce RTX 3070 Laptop GPU, driver 610.60). It reported 65 °C, 2% utilisation, 1046 of 8192 MiB memory and 26.6 W, matching Task Manager, and exited 0. ECC is not available on this card, so it was skipped as `n/a`.
- **Monitoring stack:** in a GitHub Codespace, which has no GPU, using the fake `nvidia-smi`. Prometheus scraped the exporter, and with the GPU set to 95 °C, `GpuTemperatureCritical` went from pending to firing after 2 minutes while the healthy-GPU alerts stayed inactive.
- **No GPU:** the check returned UNKNOWN with exit code 3 (`nvidia-smi not found`).

## Tests

```bash
pip install pytest && python3 -m pytest -q tests                               # 16 tests
promtool check config prometheus/prometheus.yml
promtool test rules prometheus/tests/gpu-alerts.test.yml                       # 8 alert tests
```

CI runs all of this on every push, then starts the exporter with the fake GPU, brings up Prometheus and Grafana, and checks that Prometheus scrapes the GPU metrics and loads all 8 alerts.

## Data-centre GPUs and Kubernetes

On Kubernetes GPU clusters, NVIDIA's **DCGM exporter** (installed by the NVIDIA GPU Operator) is the usual source of these metrics. This lab does not use DCGM. The alerts above port to it by swapping the metric names:

| This lab | DCGM exporter |
|---|---|
| `gpu_temperature_celsius` | `DCGM_FI_DEV_GPU_TEMP` |
| `gpu_utilization_ratio` | `DCGM_FI_DEV_GPU_UTIL / 100` |
| `gpu_memory_used_bytes` | `DCGM_FI_DEV_FB_USED` (MiB) |
| `gpu_power_draw_watts` | `DCGM_FI_DEV_POWER_USAGE` |
| `gpu_ecc_uncorrected_errors` | `DCGM_FI_DEV_ECC_DBE_VOL_TOTAL` |
| Xid codes (kernel log only here) | `DCGM_FI_DEV_XID_ERRORS` |
