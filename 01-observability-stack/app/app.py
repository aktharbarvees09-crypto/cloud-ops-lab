"""Tiny demo service for the lab.

Exposes:
  /         -> hello payload (can be made to fail with ERROR_RATE)
  /healthz  -> liveness/readiness probe
  /metrics  -> Prometheus text format (no third-party libraries needed)

Environment variables:
  APP_PORT     port to listen on (default 8080)
  APP_VERSION  version string reported in / and in metrics (default "dev")
  ERROR_RATE   fraction of "/" requests that return HTTP 500, 0.0-1.0 (default 0.0)
  LATENCY_MS   extra artificial latency added to "/" in milliseconds (default 0)
"""

from __future__ import annotations

import json
import os
import random
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

APP_PORT = int(os.environ.get("APP_PORT", "8080"))
APP_VERSION = os.environ.get("APP_VERSION", "dev")

# Histogram buckets in seconds
BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0)

_lock = threading.Lock()
_requests: dict[tuple[str, str], int] = {}
_hist_counts: dict[str, list[int]] = {}
_hist_sum: dict[str, float] = {}
_hist_total: dict[str, int] = {}
START_TIME = time.time()


def _float_env(name: str, default: float) -> float:
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return default


def record(path: str, code: int, duration: float) -> None:
    with _lock:
        key = (path, str(code))
        _requests[key] = _requests.get(key, 0) + 1
        counts = _hist_counts.setdefault(path, [0] * len(BUCKETS))
        for i, upper in enumerate(BUCKETS):
            if duration <= upper:
                counts[i] += 1
        _hist_sum[path] = _hist_sum.get(path, 0.0) + duration
        _hist_total[path] = _hist_total.get(path, 0) + 1


def render_metrics() -> str:
    lines = [
        "# HELP app_info Static information about the running app.",
        "# TYPE app_info gauge",
        f'app_info{{version="{APP_VERSION}"}} 1',
        "# HELP app_start_time_seconds Unix time the process started.",
        "# TYPE app_start_time_seconds gauge",
        f"app_start_time_seconds {START_TIME:.3f}",
        "# HELP http_requests_total Total HTTP requests by path and status code.",
        "# TYPE http_requests_total counter",
    ]
    with _lock:
        for (path, code), value in sorted(_requests.items()):
            lines.append(f'http_requests_total{{path="{path}",code="{code}"}} {value}')
        lines += [
            "# HELP http_request_duration_seconds HTTP request latency.",
            "# TYPE http_request_duration_seconds histogram",
        ]
        for path, counts in sorted(_hist_counts.items()):
            for upper, count in zip(BUCKETS, counts, strict=True):
                lines.append(
                    f'http_request_duration_seconds_bucket{{path="{path}",le="{upper}"}} {count}'
                )
            lines.append(
                f'http_request_duration_seconds_bucket{{path="{path}",le="+Inf"}} {_hist_total[path]}'
            )
            lines.append(f'http_request_duration_seconds_sum{{path="{path}"}} {_hist_sum[path]:.6f}')
            lines.append(f'http_request_duration_seconds_count{{path="{path}"}} {_hist_total[path]}')
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    server_version = "cloud-ops-lab-app"

    def _send(self, code: int, body: str, content_type: str = "application/json") -> None:
        payload = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self) -> None:
        started = time.perf_counter()
        path = self.path.split("?", 1)[0]

        if path == "/metrics":
            self._send(200, render_metrics(), "text/plain; version=0.0.4")
            return  # metrics scrapes are not counted as user traffic

        if path == "/healthz":
            code, body = 200, json.dumps({"status": "ok"})
        elif path == "/":
            latency_ms = _float_env("LATENCY_MS", 0.0)
            if latency_ms > 0:
                time.sleep(latency_ms / 1000.0)
            if random.random() < _float_env("ERROR_RATE", 0.0):
                code, body = 500, json.dumps({"error": "injected failure"})
            else:
                code, body = 200, json.dumps({"message": "hello from cloud-ops-lab", "version": APP_VERSION})
        else:
            path = "other"  # keep label cardinality bounded
            code, body = 404, json.dumps({"error": "not found"})

        self._send(code, body)
        record(path, code, time.perf_counter() - started)

    def log_message(self, fmt: str, *args) -> None:
        # One structured line per request, easy to ship to a log pipeline.
        print(json.dumps({"ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "client": self.client_address[0],
                          "request": fmt % args}), flush=True)


def main() -> None:
    server = ThreadingHTTPServer(("0.0.0.0", APP_PORT), Handler)
    print(json.dumps({"event": "startup", "port": APP_PORT, "version": APP_VERSION}), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
