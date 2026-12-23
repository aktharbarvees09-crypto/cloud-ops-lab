#!/usr/bin/env python3
"""LLM log summarizer: turns raw Linux/app logs into an incident summary.

Works with any OpenAI-compatible chat API, including a local Ollama model
(free, no key needed) or a hosted provider.

Usage:
  python log_summarizer.py /var/log/syslog --tail 300
  journalctl -u nginx --since "1 hour ago" | python log_summarizer.py -

Env vars:
  LLM_BASE_URL  default http://localhost:11434/v1  (Ollama)
  LLM_MODEL     default llama3.2
  LLM_API_KEY   optional (needed for hosted providers)
  LLM_TIMEOUT   seconds to wait for the model, default 120

Exit codes: 0 = low/medium, 2 = high/critical, 1 = model unreachable,
too slow, or returned output that failed validation.
"""
import argparse
import json
import os
import re
import sys
import urllib.request

SECRET_PATTERNS = [
    (re.compile(r"(?i)(password|passwd|pwd|token|secret|api[_-]?key)\s*[=:]\s*\S+"), r"\1=[REDACTED]"),
    (re.compile(r"\b\d{1,3}(?:\.\d{1,3}){3}\b"), "[IP]"),
    (re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+"), "[EMAIL]"),
]

PROMPT = (
    "You are an SRE assistant. Read the log lines and reply ONLY with JSON: "
    '{"severity": "low|medium|high|critical", "summary": "...", '
    '"likely_cause": "...", "next_steps": ["...", "..."]}. '
    "Base every statement on the logs; say 'unknown' if unsure."
)


def redact(text: str) -> str:
    """Remove secrets, IPs and emails before sending logs to a model."""
    for pattern, repl in SECRET_PATTERNS:
        text = pattern.sub(repl, text)
    return text


def read_logs(path: str, tail: int) -> str:
    if path == "-":
        lines = sys.stdin.read().splitlines()
    else:
        with open(path, encoding="utf-8", errors="replace") as src:
            lines = src.read().splitlines()
    return "\n".join(lines[-tail:])


def call_llm(logs: str) -> str:
    base = os.getenv("LLM_BASE_URL", "http://localhost:11434/v1").rstrip("/")
    body = {
        "model": os.getenv("LLM_MODEL", "llama3.2"),
        "temperature": 0,
        "messages": [{"role": "system", "content": PROMPT},
                     {"role": "user", "content": logs}],
    }
    req = urllib.request.Request(base + "/chat/completions",
                                 data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    key = os.getenv("LLM_API_KEY")
    if key:
        req.add_header("Authorization", f"Bearer {key}")
    # CPU-only machines can need several minutes for larger models.
    timeout = float(os.getenv("LLM_TIMEOUT", "120"))
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)["choices"][0]["message"]["content"]


def parse_result(raw: str) -> dict:
    """Validate the model output so bad answers never reach on-call silently."""
    match = re.search(r"\{.*\}", raw, re.S)
    if not match:
        raise ValueError("model did not return JSON")
    data = json.loads(match.group(0))
    for field in ("severity", "summary", "likely_cause", "next_steps"):
        if field not in data:
            raise ValueError(f"missing field: {field}")
    if data["severity"] not in {"low", "medium", "high", "critical"}:
        raise ValueError(f"invalid severity: {data['severity']}")
    return data


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("path", help="log file, or - for stdin")
    ap.add_argument("--tail", type=int, default=200)
    args = ap.parse_args()
    logs = redact(read_logs(args.path, args.tail))
    try:
        result = parse_result(call_llm(logs))
    except OSError as exc:  # connection refused, DNS failure, timeout
        print(f"error: model request failed ({exc}). Is the model running? "
              "On slow machines raise LLM_TIMEOUT or use a smaller model.", file=sys.stderr)
        return 1
    except ValueError as exc:
        print(f"error: model output failed validation: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    return 2 if result["severity"] in {"high", "critical"} else 0


if __name__ == "__main__":
    sys.exit(main())
