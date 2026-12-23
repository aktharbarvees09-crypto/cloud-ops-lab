# Runbook: GPU unhealthy

**Alerts:** `GpuQueryFailing` (critical), `GpuMissing` (critical), `GpuEccUncorrectedErrors` (critical), `GpuTemperatureCritical` (critical), `GpuTemperatureHigh` (warning), `GpuMemoryNearlyFull` (warning), `GpuExporterDown` (warning), `GpuIdle` (info).

**Impact:** jobs on the GPU slow down (throttling), fail (out of memory, driver errors) or, with uncorrected ECC errors, may return wrong results without failing.

## 1. Confirm

Run the check on the host. It gives the same verdict as the alerts:

```bash
python3 07-gpu-monitoring/gpu_check.py --expect-gpus 4     # use the number of GPUs the host should have
nvidia-smi                                                   # full picture: processes, memory, temperature
```

If the check passes but the alert is firing, look at the monitoring path instead: `GpuExporterDown` means Prometheus cannot reach `gpu_check.py --serve` (process stopped, firewall, wrong port).

## 2. Contain

Stop new work from landing on a bad GPU before you start investigating:

```bash
# Kubernetes
kubectl cordon <node>
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data   # only for ECC errors or a lost GPU
# Slurm
scontrol update nodename=<node> state=drain reason="GPU unhealthy"
```

For `GpuTemperatureHigh` or `GpuMemoryNearlyFull`, cordoning is usually enough: let running jobs finish.

## 3. Diagnose

| Alert | Look at | Usual causes |
|---|---|---|
| `GpuQueryFailing` | `nvidia-smi` output, `journalctl -k \| grep -i -e nvrm -e xid` | Driver crashed or not loaded; "Driver/library version mismatch" after a driver update without a reboot; GPU hung |
| `GpuMissing` | `lspci \| grep -i nvidia`, kernel log for **Xid 79** | GPU has fallen off the PCIe bus: power, overheating or hardware fault |
| `GpuEccUncorrectedErrors` | `nvidia-smi -q -d ECC`, kernel log for **Xid 48, 63, 64, 94, 95** | Failing GPU memory |
| `GpuTemperature*` | `nvidia-smi -q -d TEMPERATURE,PERFORMANCE` (shows throttle reasons) | Blocked airflow, failed fan, hot data-centre aisle, sustained full load |
| `GpuMemoryNearlyFull` | `nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv` | A job that is too large, or a leaked process still holding memory |
| `GpuIdle` | Utilisation panel in Grafana | Finished job left the instance running; scheduler not placing work |

Common Xid codes in the kernel log:

| Xid | Meaning | Usually |
|---|---|---|
| 13, 31, 43 | Engine exception, memory page fault, GPU stopped processing | The application, not the hardware |
| 48 | Double-bit (uncorrected) ECC error | Hardware: drain the GPU |
| 63, 64 | ECC page retirement or row remapping event | Hardware: check how often it happens |
| 74 | NVLink error | Hardware or cabling between GPUs |
| 79 | GPU has fallen off the bus | Hardware, power or overheating |
| 94, 95 | Contained / uncontained ECC error | Hardware: 95 needs a GPU reset or reboot |

**Windows workstation or laptop:** the equivalent of a driver crash is Event Viewer → Windows Logs → System, source `nvlddmkm`, event ID 4101 ("Display driver stopped responding and has successfully recovered").

## 4. Fix

| Problem | Fix |
|---|---|
| Version mismatch after a driver update | Reboot (or unload and reload the `nvidia` kernel modules when no jobs are running) |
| Hung GPU, no processes left on it | `sudo nvidia-smi --gpu-reset -i <index>`; reboot if the reset fails |
| Uncorrected ECC errors | Reset the GPU to clear the volatile count. If errors come back, take the GPU out of service and raise a hardware ticket with the vendor |
| GPU fell off the bus | Reboot. If it happens again, raise a hardware ticket |
| Overheating | Fix airflow or the fan; reduce the power limit as a stopgap: `sudo nvidia-smi -i <index> -pl <watts>` |
| Memory full | Stop the leaked process, or move the job to a GPU with more memory |
| Idle paid GPU | Scale the instance or node pool down |

## 5. Verify

```bash
python3 07-gpu-monitoring/gpu_check.py --expect-gpus 4; echo "exit $?"   # expect 0
```

Then check the alert has resolved in Prometheus (`/alerts`) and uncordon the node: `kubectl uncordon <node>`.

## 6. Record

For any critical GPU alert, note the GPU serial or UUID (`nvidia-smi -q | grep -i -e serial -e uuid`), the Xid codes and the fix in the incident ticket. The same GPU failing twice is a hardware replacement, not another reset. Use the [post-incident review template](post-incident-review-template.md) if users were affected.
