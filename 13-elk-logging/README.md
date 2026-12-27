# Lab 13 – ELK logging

Central logging with the Elastic Stack 9.6: Nginx access logs and Linux system logs are collected by Filebeat, parsed into fields by Logstash, stored in Elasticsearch and shown on a Kibana dashboard. An alert fires when server errors spike.

```
Nginx access log ─┐
                  ├─ Filebeat ── Logstash (grok, dates, types) ── Elasticsearch ── Kibana dashboard
Linux auth/syslog ┘                 │                                   │           + error-spike alert
                                    └─ lines it cannot parse ─ unparsed-*  (kept, never dropped)
```

| File | What it does |
|---|---|
| `docker-compose.yml` | Elasticsearch, Logstash, Kibana, Filebeat, Nginx and a one-shot `setup` step; security on, ports bound to localhost only |
| `elasticsearch/setup.sh` | Sets the `kibana_system` password, creates a Logstash user that may only add documents to the log indices, index templates with real types (status code is a number, IP is an IP) and a 7-day retention policy |
| `logstash/pipeline/logstash.conf` | Parses Nginx lines (method, URL, status, bytes, user agent, response time) and syslog lines (host, process, PID), plus failed and accepted SSH logins (user, source IP, port) |
| `filebeat/filebeat.yml` | Tails the Nginx and Linux log files |
| `kibana_setup.sh` | Imports the dashboard and creates the alert; safe to run again |
| `kibana/make_dashboard.py` | Builds the dashboard file `kibana/lab13-dashboard.ndjson` |
| `send_test_logs.sh` | Generates normal traffic, an error spike, or a badly formatted line |
| `check_ingest.sh` | Monitoring check for the pipeline itself: CRITICAL when logs stop arriving, WARNING when lines fail to parse |
| `tests/elk_test.sh` | End-to-end test: start everything, send logs, check every count and field, trip the alert |

## Run it

Needs Docker with about 4 GB of free memory. On Linux, Elasticsearch also needs `sudo sysctl -w vm.max_map_count=262144`.

```bash
cd 13-elk-logging
cp .env.example .env              # then change every password in .env
docker compose up -d
./kibana_setup.sh                 # once Kibana is up (about a minute)
./send_test_logs.sh normal
```

Open Kibana at http://localhost:5601 (user `elastic`, password from `.env`) and go to **Dashboards → Lab 13 - Web and Linux logs**:
- **Requests by status code:** web requests over time, coloured by status
- **Nginx 5xx server errors:** client, method, URL and response time for every server error
- **Failed SSH logins:** host, user and source IP

Then trigger the alert:

```bash
./send_test_logs.sh spike         # 30 server errors
./check_ingest.sh -i 'nginx-*' -i 'linux-*'
```

The rule **Nginx 5xx error spike** (Stack Management → Rules) counts responses with status 500 or above in the last minute, every 10 seconds, and fires above 10. It writes to the `lab-alerts` index so the test can read it back. In a real setup, point the same rule at an email, Slack or Microsoft Teams connector.

`./tests/elk_test.sh` runs the whole check by hand. It leaves the stack running; stop it with `docker compose down -v`.

## What the test proves

GitHub Actions runs `tests/elk_test.sh` on every pull request and on `main`. All checks passed on the first CI run:

```
ok: all 55 Nginx requests indexed after 13s
ok: requests with status 200 = 50
ok: requests with status 4xx (a number range, so the field is numeric) = 5
ok: requests with a response time = 55
ok: failed SSH logins = 3
ok: accepted SSH logins = 1
ok: failed logins from 203.0.113.0/24 (an IP range, so the field is an IP) = 2
ok: lines that failed to parse = 0
ok: the bad line is in unparsed-* after 18s
ok: alerts before the spike = 0
ok: the alert fired and wrote to lab-alerts after 25s
alert document: {"rule": "Nginx 5xx error spike", "errors_last_minute": "30", "fired_at": "2026-12-27T16:23:48.613Z"}
ALL ELK TESTS PASSED
```

It also checks that the dashboard import succeeds, that running `kibana_setup.sh` twice works, that `check_ingest.sh` reports CRITICAL for an index with no logs and WARNING after a parse failure, and that the Logstash pipeline passes `--config.test_and_exit`.

## Break it / fix it

| Do this | What you see |
|---|---|
| `docker compose stop filebeat`, wait 15 minutes | `check_ingest.sh`: `CRITICAL - no logs in nginx-* for 15 minutes`. Fix: `docker compose start filebeat`; Filebeat resumes where it stopped, so nothing is lost |
| `./send_test_logs.sh bad` | The line is in `unparsed-*` with the tag `_grokparsefailure`, and `check_ingest.sh` gives a WARNING. Fix the grok pattern, not the data |
| Change `log_format` in `nginx/default.conf` and restart Nginx | New lines stop parsing and land in `unparsed-*`: the log format and the grok pattern must change together |
| `./kibana_setup.sh -t 50`, then `send_test_logs.sh spike` | 30 errors no longer fire the alert |

## Notes

- Security stays on (`xpack.security.enabled`), and every service has its own user. HTTP between the containers is plain text to keep the lab small; production needs TLS between Filebeat, Logstash and Elasticsearch.
- Index templates set field types before the first document arrives. Without them, a status code could be stored as text, and `status >= 500` would never match.
- Filebeat 9 identifies files by a fingerprint of their first 1 KiB by default, so small new files are not read until they reach 1 KiB. The lab uses inode-based identity so short test files are read straight away.
- The 7-day retention policy (`lab-logs`) deletes old daily indices automatically.
