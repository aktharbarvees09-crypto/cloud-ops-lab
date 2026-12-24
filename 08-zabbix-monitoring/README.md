# Lab 08 – Zabbix monitoring

A Zabbix 7.0 LTS stack in Docker, configured entirely through the Zabbix API, with an application health alert that is proven to fire and clear in CI.

| Piece | What it does |
|---|---|
| `docker-compose.yml` | Zabbix server, web frontend and API, PostgreSQL, and one monitored host (`web-01`, Zabbix agent 2) |
| `zabbix_lab.py` | Python (standard library only) client for the Zabbix JSON-RPC API: setup, data checks, alert tests, problem report |
| `tests/` | 13 pytest tests against a fake API, including Bearer-token handling and exit codes |

What `setup` creates (safe to run again; it only creates what is missing):

- Host group **Lab servers** and host **web-01**, polled by the server over the agent interface (passive checks, port 10050)
- The built-in **Linux by Zabbix agent** template: CPU, memory, disk, network, processes and agent availability
- A **trapper item** `app.health` that the application pushes its own health result into (1 = OK, 0 = failing)
- A **High** severity trigger `Application health check failing on web-01`: `last(/web-01/app.health)=0`

## Run it

```bash
cd 08-zabbix-monitoring
docker compose up -d
python3 zabbix_lab.py --timeout 300 wait-api   # the first start creates the database schema (1-2 minutes)
python3 zabbix_lab.py setup
python3 zabbix_lab.py wait-data --key agent.ping
```

Open http://localhost:8080 (user `Admin`, password `zabbix`) and go to **Monitoring → Hosts → web-01 → Latest data**.

## Break it / fix it

```bash
python3 zabbix_lab.py push 0                        # the application reports a failure
python3 zabbix_lab.py trigger-state --expect problem
python3 zabbix_lab.py problems                       # CRITICAL - lists the High problem, exit code 2
python3 zabbix_lab.py push 1                         # the application recovers
python3 zabbix_lab.py trigger-state --expect ok
```

Then try the template's own alerts:

- `docker compose stop zabbix-agent` → after 3 minutes, **Zabbix agent is not available** fires. Start it again and it resolves.

`problems` uses monitoring-style exit codes (0 OK, 1 Warning/Average, 2 High/Disaster, 3 Unknown), so it can run from cron or another monitoring system.

## When the application alert fires

1. Check the service and its recent logs on the host (`systemctl status <service>`, `journalctl -u <service> --since "-15 min"`).
2. Check what changed recently: deployments, config, certificates, disk space.
3. Fix the cause, let the application push a fresh `1`, and confirm the trigger returns to OK.
4. Acknowledge the problem in Zabbix with what you found, so the next on-call engineer has the history.

## CI

GitHub Actions starts the real stack on every commit and checks, in order:

1. The API answers.
2. `setup` creates the objects, and a second run creates nothing.
3. The server has collected `agent.ping` from the agent.
4. Pushing `0` turns the trigger to PROBLEM and `problems` reports it as High. Pushing `1` turns it back to OK.

## Security notes

- Change the `Admin` password and set `POSTGRES_PASSWORD` in a `.env` file before using this anywhere but your laptop.
- The agent accepts connections only from `zabbix-server` (`ZBX_SERVER_HOST`).
- In production, put the frontend behind TLS (see the Nginx setup in Lab 01) and use API tokens with limited roles instead of the Admin login.
