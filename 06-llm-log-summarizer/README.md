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

## Tests
```bash
pip install pytest && pytest -q
```
The tests mock the model, so CI needs no API key. They cover redaction, output validation and an end-to-end run.
