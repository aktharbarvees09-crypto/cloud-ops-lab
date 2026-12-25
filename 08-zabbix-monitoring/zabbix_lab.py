#!/usr/bin/env python3
"""zabbix_lab.py - set up and test Zabbix monitoring through the Zabbix JSON-RPC API.

Commands (Nagios-style exit codes: 0 OK, 1 warning, 2 critical, 3 unknown):
  wait-api                         wait until the Zabbix frontend and API answer
  setup                            create the host group, host, trapper item and trigger (safe to re-run)
  wait-data --key KEY              wait until the server has collected a value for KEY on the host
  push VALUE                       send a value to the app.health trapper item (history.push)
  trigger-state [--expect STATE]   print the trigger state; with --expect ok|problem, wait for it
  problems                         list active problems on the host; exit code follows the worst severity

Settings come from the environment: ZABBIX_URL, ZABBIX_USER, ZABBIX_PASSWORD.
Only the Python standard library is used.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from typing import Any

HOST = "web-01"
HOST_DNS = "zabbix-agent"  # the agent container's name on the Compose network
GROUP = "Lab servers"
TEMPLATE = "Linux by Zabbix agent"
# Linking the template copies hundreds of items, triggers and discovery rules in one database
# transaction. On a small CI machine this took about 3 minutes. The request is sent once and given
# plenty of time: sending it again while the first is still running makes both collide in the database.
HOST_CREATE_TIMEOUT = 600.0
ITEM_KEY = "app.health"
TRIGGER = "Application health check failing on {HOST.NAME}"
SEVERITY = {0: "NOT CLASSIFIED", 1: "INFO", 2: "WARNING", 3: "AVERAGE", 4: "HIGH", 5: "DISASTER"}

OK, WARNING, CRITICAL, UNKNOWN = 0, 1, 2, 3


class ZabbixError(Exception):
    """The API returned an error, or did not answer in time."""


class ZabbixAPI:
    """A small JSON-RPC 2.0 client for the Zabbix 7.0 API (Bearer-token authentication)."""

    def __init__(self, url: str, timeout: float = 60.0) -> None:
        self.url = url
        self.timeout = timeout
        self.token: str | None = None
        self._id = 0

    def call(self, method: str, params: Any = None, auth: bool = True, timeout: float | None = None) -> Any:
        self._id += 1
        body = json.dumps({"jsonrpc": "2.0", "method": method, "params": params or {}, "id": self._id}).encode()
        headers = {"Content-Type": "application/json-rpc"}
        if auth and self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        request = urllib.request.Request(self.url, data=body, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(request, timeout=timeout or self.timeout) as response:
                reply = json.load(response)
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
            raise ZabbixError(f"{method}: no valid answer from {self.url} ({exc})") from exc
        if "error" in reply:
            err = reply["error"]
            raise ZabbixError(f"{method}: {err.get('message', '')} {err.get('data', '')}".strip())
        return reply["result"]

    def login(self, user: str, password: str) -> None:
        self.token = self.call("user.login", {"username": user, "password": password}, auth=False)


def wait_for(check: Callable[[], Any], timeout: float, interval: float = 5.0, what: str = "condition") -> Any:
    """Call check() until it returns something truthy or the timeout passes. Errors count as 'not yet'."""
    deadline = time.monotonic() + timeout
    last_error = ""
    while True:
        try:
            result = check()
            if result:
                return result
        except ZabbixError as exc:
            last_error = f" (last error: {exc})"
        if time.monotonic() >= deadline:
            raise ZabbixError(f"timed out after {timeout:.0f}s waiting for {what}{last_error}")
        time.sleep(interval)


def host_id(api: ZabbixAPI) -> str:
    hosts = api.call("host.get", {"output": ["hostid"], "filter": {"host": [HOST]}})
    if not hosts:
        raise ZabbixError(f"host {HOST} does not exist yet - run 'setup' first")
    return hosts[0]["hostid"]


def setup(api: ZabbixAPI) -> list[str]:
    """Create whatever is missing and return the names of the objects created."""
    created = []

    groups = api.call("hostgroup.get", {"output": ["groupid"], "filter": {"name": [GROUP]}})
    if groups:
        group_id = groups[0]["groupid"]
    else:
        group_id = api.call("hostgroup.create", {"name": GROUP})["groupids"][0]
        created.append(f"host group '{GROUP}'")

    templates = api.call("template.get", {"output": ["templateid"], "filter": {"host": [TEMPLATE]}})
    if not templates:
        raise ZabbixError(f"template '{TEMPLATE}' not found - is this Zabbix 7.0?")

    hosts = api.call("host.get", {"output": ["hostid"], "filter": {"host": [HOST]}})
    if hosts:
        hid = hosts[0]["hostid"]
    else:
        hid = api.call("host.create", {
            "host": HOST,
            "groups": [{"groupid": group_id}],
            "templates": [{"templateid": templates[0]["templateid"]}],
            # type 1 = Zabbix agent (passive checks: the server polls the agent on port 10050)
            "interfaces": [{"type": 1, "main": 1, "useip": 0, "ip": "", "dns": HOST_DNS, "port": "10050"}],
        }, timeout=HOST_CREATE_TIMEOUT)["hostids"][0]
        created.append(f"host '{HOST}' linked to '{TEMPLATE}'")

    items = api.call("item.get", {"output": ["itemid"], "hostids": [hid], "filter": {"key_": ITEM_KEY}})
    if not items:
        api.call("item.create", {
            "name": "Application health (1 = OK, 0 = failing)",
            "key_": ITEM_KEY,
            "hostid": hid,
            "type": 2,  # Zabbix trapper: values are pushed in, not polled
            "value_type": 3,  # numeric unsigned
            "description": "Pushed by the application's own health check, or by 'zabbix_lab.py push'.",
        })
        created.append(f"trapper item '{ITEM_KEY}'")

    triggers = api.call("trigger.get", {"output": ["triggerid"], "hostids": [hid],
                                        "filter": {"description": [TRIGGER]}})
    if not triggers:
        api.call("trigger.create", {
            "description": TRIGGER,
            "expression": f"last(/{HOST}/{ITEM_KEY})=0",
            "priority": 4,  # High
            "comments": "Runbook: check the application service and its logs on the host, then push a fresh result.",
        })
        created.append("trigger 'Application health check failing' (High)")

    return created


def item_last_clock(api: ZabbixAPI, key: str) -> int:
    items = api.call("item.get", {"output": ["lastclock", "lastvalue"], "hostids": [host_id(api)],
                                  "filter": {"key_": key}})
    if not items:
        raise ZabbixError(f"item {key} not found on {HOST}")
    return int(items[0]["lastclock"])


def push(api: ZabbixAPI, value: int) -> None:
    """Send one value to the trapper item. The server only accepts it once the item is in its
    configuration cache (a few seconds after 'setup'), so the caller retries."""
    result = api.call("history.push", [{"host": HOST, "key": ITEM_KEY, "value": str(value)}])
    errors = [d["error"] for d in result.get("data", []) if "error" in d]
    if errors:
        raise ZabbixError(f"history.push rejected the value: {'; '.join(errors)}")


def trigger_state(api: ZabbixAPI) -> str:
    triggers = api.call("trigger.get", {"output": ["value"], "hostids": [host_id(api)],
                                        "filter": {"description": [TRIGGER]}})
    if not triggers:
        raise ZabbixError("the application trigger does not exist yet - run 'setup' first")
    return "problem" if triggers[0]["value"] == "1" else "ok"


def problems(api: ZabbixAPI) -> tuple[int, list[str]]:
    rows = api.call("problem.get", {"output": ["eventid", "name", "severity", "clock"],
                                    "hostids": [host_id(api)], "sortfield": ["eventid"], "sortorder": "DESC"})
    lines, worst = [], -1
    for row in rows:
        severity = int(row["severity"])
        worst = max(worst, severity)
        since = time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(int(row["clock"])))
        lines.append(f"{SEVERITY.get(severity, severity):<14} {row['name']} (since {since} UTC)")
    if worst >= 4:
        return CRITICAL, lines
    if worst >= 2:
        return WARNING, lines
    return OK, lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--url", default=os.environ.get("ZABBIX_URL", "http://localhost:8080/api_jsonrpc.php"))
    parser.add_argument("--timeout", type=float, default=180, help="seconds to wait in wait-* commands")
    parser.add_argument("--api-timeout", type=float, default=float(os.environ.get("ZABBIX_API_TIMEOUT", "60")),
                        help="seconds to wait for one API answer (creating a host from a template can be slow)")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("wait-api")
    sub.add_parser("setup")
    wait_data = sub.add_parser("wait-data")
    wait_data.add_argument("--key", default="agent.ping")
    push_cmd = sub.add_parser("push")
    push_cmd.add_argument("value", type=int, choices=[0, 1])
    state_cmd = sub.add_parser("trigger-state")
    state_cmd.add_argument("--expect", choices=["ok", "problem"])
    sub.add_parser("problems")
    args = parser.parse_args(argv)

    api = ZabbixAPI(args.url, timeout=args.api_timeout)
    try:
        if args.command == "wait-api":
            version = wait_for(lambda: api.call("apiinfo.version", auth=False), args.timeout, what="the Zabbix API")
            print(f"OK - Zabbix API {version} is answering at {args.url}")
            return OK

        api.login(os.environ.get("ZABBIX_USER", "Admin"), os.environ.get("ZABBIX_PASSWORD", "zabbix"))

        if args.command == "setup":
            created = setup(api)
            print("OK - created: " + ", ".join(created) if created else "OK - everything already exists")
        elif args.command == "wait-data":
            clock = wait_for(lambda: item_last_clock(api, args.key), args.timeout, what=f"the first {args.key} value")
            print(f"OK - {HOST} {args.key} collected at {time.strftime('%H:%M:%S', time.gmtime(clock))} UTC")
        elif args.command == "push":
            wait_for(lambda: push(api, args.value) or True, args.timeout, interval=3, what="history.push to succeed")
            print(f"OK - pushed {ITEM_KEY}={args.value} for {HOST}")
        elif args.command == "trigger-state":
            if args.expect:
                wait_for(lambda: trigger_state(api) == args.expect, args.timeout, interval=3,
                         what=f"the trigger to become {args.expect.upper()}")
            state = trigger_state(api)
            print(f"{'CRITICAL' if state == 'problem' else 'OK'} - application trigger is {state.upper()}")
            return CRITICAL if state == "problem" else OK
        elif args.command == "problems":
            code, lines = problems(api)
            print(f"{['OK', 'WARNING', 'CRITICAL'][code]} - {len(lines)} active problem(s) on {HOST}")
            for line in lines:
                print("  " + line)
            return code
        return OK
    except ZabbixError as exc:
        print(f"UNKNOWN - {exc}")
        return UNKNOWN


if __name__ == "__main__":
    sys.exit(main())
