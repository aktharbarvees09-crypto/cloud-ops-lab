#!/usr/bin/env python3
"""GPU health check and Prometheus exporter for NVIDIA GPUs, built on nvidia-smi.

Check mode (the default) prints one line per GPU and exits with a
Nagios-style code, so it fits cron, Nagios/Icinga or a Zabbix agent:
  0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN (the check itself could not run).

Serve mode exposes the same readings as Prometheus metrics. nvidia-smi is
run on every scrape, so the numbers are always current.

Usage:
  python gpu_check.py                     # check every GPU
  python gpu_check.py --expect-gpus 4     # CRITICAL if a GPU has dropped off the bus
  python gpu_check.py --json
  python gpu_check.py --serve 9835        # http://127.0.0.1:9835/metrics

Works on Linux and Windows. Only the standard library is used.
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import subprocess
import sys
from collections.abc import Callable
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

OK, WARNING, CRITICAL, UNKNOWN = 0, 1, 2, 3
STATUS = {OK: "OK", WARNING: "WARNING", CRITICAL: "CRITICAL", UNKNOWN: "UNKNOWN"}

# Fields asked from nvidia-smi, in this order. All of them are valid on every
# current driver; values a GPU does not support come back as "[N/A]".
FIELDS = (
    "index", "name", "uuid", "driver_version",
    "temperature.gpu", "utilization.gpu", "memory.used", "memory.total",
    "power.draw", "power.limit", "ecc.errors.uncorrected.volatile.total",
)
TEXT_FIELDS = {"name", "uuid", "driver_version"}
MISSING = {"", "n/a", "[n/a]", "not supported", "[not supported]", "[unknown error]"}
MIB = 1024 * 1024


class GpuQueryError(Exception):
    """nvidia-smi could not be run or gave no usable answer."""

    def __init__(self, message: str, status: int):
        super().__init__(message)
        self.status = status


@dataclass(frozen=True)
class Thresholds:
    temp_warn: float = 80
    temp_crit: float = 90
    mem_warn: float = 90
    mem_crit: float = 98


def _value(field: str, raw: str):
    raw = raw.strip()
    if raw.lower() in MISSING:
        return None
    if field in TEXT_FIELDS:
        return raw
    try:
        return float(raw)
    except ValueError:
        return None


def parse_csv(text: str) -> list[dict]:
    """Parse `nvidia-smi --format=csv,noheader,nounits` output."""
    gpus = []
    for row in csv.reader(io.StringIO(text), skipinitialspace=True):
        if not row:
            continue
        if len(row) != len(FIELDS):
            raise GpuQueryError(f"unexpected nvidia-smi output: {','.join(row)}", UNKNOWN)
        gpu = {field: _value(field, raw) for field, raw in zip(FIELDS, row, strict=True)}
        if gpu["index"] is None:
            raise GpuQueryError(f"nvidia-smi row has no GPU index: {','.join(row)}", UNKNOWN)
        gpu["index"] = int(gpu["index"])
        gpus.append(gpu)
    return gpus


def query_gpus(nvidia_smi: str = "nvidia-smi", timeout: float = 15) -> list[dict]:
    cmd = [nvidia_smi, "--query-gpu=" + ",".join(FIELDS), "--format=csv,noheader,nounits"]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
    except FileNotFoundError:
        raise GpuQueryError(f"{nvidia_smi} not found: is the NVIDIA driver installed?", UNKNOWN) from None
    except subprocess.TimeoutExpired:
        raise GpuQueryError(f"{nvidia_smi} did not answer within {timeout:g}s (driver hung?)", CRITICAL) from None
    if proc.returncode != 0:
        # e.g. "No devices were found" or "couldn't communicate with the NVIDIA driver"
        detail = (proc.stdout + proc.stderr).strip().splitlines()
        first = detail[0] if detail else "no output"
        raise GpuQueryError(f"{nvidia_smi} failed (exit {proc.returncode}): {first}", CRITICAL)
    gpus = parse_csv(proc.stdout)
    if not gpus:
        raise GpuQueryError("nvidia-smi returned no GPUs", CRITICAL)
    return gpus


def evaluate(gpu: dict, th: Thresholds) -> tuple[int, list[str]]:
    """Return the status of one GPU and the reasons for it."""
    status, problems = OK, []

    temp = gpu["temperature.gpu"]
    if temp is not None:
        if temp >= th.temp_crit:
            status = max(status, CRITICAL)
            problems.append(f"temperature {temp:.0f}C >= {th.temp_crit:g}C")
        elif temp >= th.temp_warn:
            status = max(status, WARNING)
            problems.append(f"temperature {temp:.0f}C >= {th.temp_warn:g}C")

    used, total = gpu["memory.used"], gpu["memory.total"]
    if used is not None and total:
        pct = 100 * used / total
        if pct >= th.mem_crit:
            status = max(status, CRITICAL)
            problems.append(f"memory {pct:.0f}% used >= {th.mem_crit:g}%")
        elif pct >= th.mem_warn:
            status = max(status, WARNING)
            problems.append(f"memory {pct:.0f}% used >= {th.mem_warn:g}%")

    ecc = gpu["ecc.errors.uncorrected.volatile.total"]
    if ecc:
        status = max(status, CRITICAL)
        problems.append(f"{ecc:.0f} uncorrected ECC error(s) since the driver loaded")

    return status, problems


def check_all(gpus: list[dict], th: Thresholds, expect_gpus: int | None = None) -> dict:
    results = []
    for gpu in gpus:
        status, problems = evaluate(gpu, th)
        results.append({"status": status, "problems": problems, "gpu": gpu})
    overall = max((r["status"] for r in results), default=OK)
    problems = []
    if expect_gpus is not None and len(gpus) < expect_gpus:
        overall = CRITICAL
        problems.append(f"found {len(gpus)} GPU(s), expected {expect_gpus} (has one dropped off the bus?)")
    return {"status": overall, "problems": problems, "gpus": results}


def _fmt(value, spec: str = ".0f", suffix: str = "") -> str:
    return "n/a" if value is None else f"{value:{spec}}{suffix}"


def format_text(report: dict) -> str:
    n = len(report["gpus"])
    lines = [f"GPU {STATUS[report['status']]} - {n} GPU(s) checked"]
    lines += [f"CRITICAL {p}" for p in report["problems"]]
    for r in report["gpus"]:
        g = r["gpu"]
        line = (f"{STATUS[r['status']]} GPU {g['index']} {g['name'] or 'unknown'}: "
                f"{_fmt(g['temperature.gpu'], suffix='C')}, util {_fmt(g['utilization.gpu'], suffix='%')}, "
                f"mem {_fmt(g['memory.used'])}/{_fmt(g['memory.total'])} MiB, "
                f"power {_fmt(g['power.draw'], '.1f', 'W')}, driver {g['driver_version'] or 'n/a'}")
        if r["problems"]:
            line += " - " + "; ".join(r["problems"])
        lines.append(line)
    return "\n".join(lines)


def _label(value) -> str:
    return str(value or "").replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def _number(value: float) -> str:
    return str(int(value)) if float(value).is_integer() else repr(float(value))


# metric name, help text, nvidia-smi field, multiplier
GPU_METRICS = (
    ("gpu_temperature_celsius", "GPU core temperature.", "temperature.gpu", 1),
    ("gpu_utilization_ratio", "Share of time the GPU was busy, 0 to 1.", "utilization.gpu", 0.01),
    ("gpu_memory_used_bytes", "GPU memory in use.", "memory.used", MIB),
    ("gpu_memory_total_bytes", "Total GPU memory.", "memory.total", MIB),
    ("gpu_power_draw_watts", "Current power draw.", "power.draw", 1),
    ("gpu_power_limit_watts", "Power limit the driver enforces.", "power.limit", 1),
    ("gpu_ecc_uncorrected_errors", "Uncorrected ECC errors since the driver loaded.",
     "ecc.errors.uncorrected.volatile.total", 1),
)


def render_metrics(gpus: list[dict] | None, th: Thresholds, expect_gpus: int | None = None) -> str:
    """Prometheus text exposition format. gpus=None means the query failed."""
    out = ["# HELP gpu_up 1 if nvidia-smi answered on this scrape, 0 if it failed.",
           "# TYPE gpu_up gauge", f"gpu_up {0 if gpus is None else 1}"]
    if expect_gpus is not None:
        out += ["# HELP gpu_expected_count Number of GPUs this host should have.",
                "# TYPE gpu_expected_count gauge", f"gpu_expected_count {expect_gpus}"]
    if gpus is None:
        return "\n".join(out) + "\n"
    out += ["# HELP gpu_count Number of GPUs nvidia-smi reported.", "# TYPE gpu_count gauge", f"gpu_count {len(gpus)}"]

    def labels(g: dict) -> str:
        return f'gpu="{g["index"]}",name="{_label(g["name"])}",uuid="{_label(g["uuid"])}"'

    for metric, help_text, field, mult in GPU_METRICS:
        samples = [f"{metric}{{{labels(g)}}} {_number(g[field] * mult)}" for g in gpus if g[field] is not None]
        if samples:
            out += [f"# HELP {metric} {help_text}", f"# TYPE {metric} gauge", *samples]

    out += ["# HELP gpu_health_status Health from this check's thresholds: 0 OK, 1 WARNING, 2 CRITICAL.",
            "# TYPE gpu_health_status gauge"]
    out += [f"gpu_health_status{{{labels(g)}}} {evaluate(g, th)[0]}" for g in gpus]
    return "\n".join(out) + "\n"


def make_server(port: int, collect: Callable[[], str], host: str = "127.0.0.1") -> ThreadingHTTPServer:
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path.split("?")[0] != "/metrics":
                self.send_error(404, "metrics are at /metrics")
                return
            body = collect().encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):  # keep the console quiet on every scrape
            pass

    return ThreadingHTTPServer((host, port), Handler)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--nvidia-smi", default="nvidia-smi", help="path to nvidia-smi (default: on PATH)")
    ap.add_argument("--expect-gpus", type=int, help="CRITICAL if fewer GPUs than this are found")
    ap.add_argument("--temp-warn", type=float, default=80, help="temperature warning, C (default 80)")
    ap.add_argument("--temp-crit", type=float, default=90, help="temperature critical, C (default 90)")
    ap.add_argument("--mem-warn", type=float, default=90, help="memory used warning, %% (default 90)")
    ap.add_argument("--mem-crit", type=float, default=98, help="memory used critical, %% (default 98)")
    ap.add_argument("--json", action="store_true", help="print JSON instead of text")
    ap.add_argument("--serve", type=int, metavar="PORT", help="serve Prometheus metrics on this port")
    ap.add_argument("--listen", default="127.0.0.1",
                    help="address to serve on (default 127.0.0.1; use 0.0.0.0 for a Prometheus container)")
    args = ap.parse_args(argv)
    th = Thresholds(args.temp_warn, args.temp_crit, args.mem_warn, args.mem_crit)

    if args.serve is not None:
        def collect() -> str:
            try:
                gpus = query_gpus(args.nvidia_smi)
            except GpuQueryError:
                gpus = None
            return render_metrics(gpus, th, args.expect_gpus)

        server = make_server(args.serve, collect, args.listen)
        print(f"Serving GPU metrics on http://{args.listen}:{server.server_port}/metrics (Ctrl+C to stop)", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            server.server_close()
        return OK

    try:
        gpus = query_gpus(args.nvidia_smi)
    except GpuQueryError as exc:
        if args.json:
            print(json.dumps({"status": STATUS[exc.status], "error": str(exc)}))
        else:
            print(f"GPU {STATUS[exc.status]} - {exc}")
        return exc.status

    report = check_all(gpus, th, args.expect_gpus)
    if args.json:
        print(json.dumps({**report, "status": STATUS[report["status"]],
                          "gpus": [{**r, "status": STATUS[r["status"]]} for r in report["gpus"]]}, indent=2))
    else:
        print(format_text(report))
    return report["status"]


if __name__ == "__main__":
    sys.exit(main())
