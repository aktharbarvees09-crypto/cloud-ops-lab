# Lab 06 – LLM Log Summarizer (Applied AI for Ops)

A small Python tool that sends recent Linux/application logs to a language model and returns a structured incident summary (severity, summary, likely cause, next steps).

**Why:** on-call engineers lose time reading noisy logs. This turns them into a short, checkable summary.

## How it works
1. Reads the last N log lines from a file or stdin (`journalctl | ...`).
2. **Redacts** passwords, tokens, IPs and emails before anything leaves the server.
3. Calls any **OpenAI-compatible API** – a local **Ollama** model (free) or a hosted provider.
4. **Validates** the model's JSON (required fields, allowed severity) so a bad answer fails loudly instead of misleading on-call.
5. Exits with code 2 for high/critical, so it can be wired into cron or alerting.

## Run it (local model, no API key)
```bash
ollama pull llama3.2
python log_summarizer.py /var/log/syslog --tail 300
journalctl -u nginx --since "1 hour ago" | python log_summarizer.py -
```
Hosted provider: set `LLM_BASE_URL`, `LLM_MODEL` and `LLM_API_KEY`.

| Setting | Default | Purpose |
|---|---|---|
| `LLM_BASE_URL` | `http://localhost:11434/v1` | OpenAI-compatible endpoint (Ollama by default) |
| `LLM_MODEL` | `llama3.2` | Model name |
| `LLM_API_KEY` | not set | Only needed for hosted providers |
| `LLM_TIMEOUT` | `120` | Seconds to wait for the model. Raise it on CPU-only machines |

| Exit code | Meaning |
|---|---|
| 0 | Severity low or medium |
| 2 | Severity high or critical |
| 1 | Model unreachable or too slow, or its output failed validation (a clear message goes to stderr) |

## Tested run
I ran it in a GitHub Codespace (2 CPU cores, 8 GB RAM, no GPU) against real error logs from [Lab 01](../01-observability-stack/), started with `ERROR_RATE=0.5` so that about half of all requests returned 500:

```bash
cd 01-observability-stack
ERROR_RATE=0.5 docker compose up -d --build
for i in $(seq 1 100); do curl -sk https://localhost:8443/ > /dev/null; done
docker compose logs --tail 300 app nginx | grep -iE "error|exception| 50[0-9] " \
  | LLM_MODEL=llama3.2:1b python3 ../06-llm-log-summarizer/log_summarizer.py - --tail 20
```

Output (exit code 0):
```json
{
  "severity": "low",
  "summary": "Repeated 500 error responses from app-1",
  "likely_cause": "Resource limit exceeded or internal server error",
  "next_steps": [
    "Increase server resources",
    "Log the error and investigate further"
  ]
}
```

What I learned from it:
- **Model size matters on CPU.** `llama3.2` (3B) timed out at 120 seconds, even with filtered input. `llama3.2:1b` answered a short prompt in about 9 seconds and completed the summary. The timeout is now configurable with `LLM_TIMEOUT`, and a timeout gives a clear message and exit code 1 instead of a stack trace.
- **Filter before sending.** Sending only the error lines keeps the prompt small, so the model answers faster.
- **Don't let the model decide paging on its own.** It rated a ~50% error rate as `low` and guessed "resource limit" as the cause, when the real cause was the injected fault. The output is a first-pass triage aid. Paging should come from metrics, such as the SLO burn-rate alerts in Lab 01.

## Tests
```bash
pip install pytest && pytest -q
```
The tests mock the model, so CI needs no API key. They cover redaction, output validation, the configurable timeout, a clean error when the model is too slow, and an end-to-end run.
