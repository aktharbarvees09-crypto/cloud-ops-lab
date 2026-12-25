import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest

import zabbix_lab as zl


class FakeZabbix:
    """In-memory stand-in for the parts of the Zabbix API the lab uses."""

    def __init__(self):
        self.groups, self.hosts, self.items, self.triggers = {}, {}, {}, {}
        self.templates = {"Linux by Zabbix agent": "10001"}
        self.calls = []
        self.trigger_value = "0"
        self.problem_rows = []
        self.push_errors = []

    def call(self, method, params=None, auth=True, timeout=None):
        self.calls.append(method)
        p = params or {}
        if method == "hostgroup.get":
            return [{"groupid": self.groups[n]} for n in p["filter"]["name"] if n in self.groups]
        if method == "hostgroup.create":
            self.groups[p["name"]] = "20"
            return {"groupids": ["20"]}
        if method == "template.get":
            return [{"templateid": self.templates[n]} for n in p["filter"]["host"] if n in self.templates]
        if method == "host.get":
            return [{"hostid": self.hosts[n]} for n in p["filter"]["host"] if n in self.hosts]
        if method == "host.create":
            assert p["interfaces"][0]["port"] == "10050"
            # linking the template is slow: one long wait, so the request is never sent twice
            assert timeout == zl.HOST_CREATE_TIMEOUT
            self.hosts[p["host"]] = "30"
            return {"hostids": ["30"]}
        if method == "item.get":
            key = p["filter"]["key_"]
            return [self.items[key]] if key in self.items else []
        if method == "item.create":
            assert p["type"] == 2, "the health item must be a trapper item"
            self.items[p["key_"]] = {"itemid": "40", "lastclock": "0", "lastvalue": "0"}
            return {"itemids": ["40"]}
        if method == "trigger.get":
            name = p["filter"]["description"][0]
            return [{"triggerid": "50", "value": self.trigger_value}] if name in self.triggers else []
        if method == "trigger.create":
            assert p["expression"] == "last(/web-01/app.health)=0"
            self.triggers[p["description"]] = p
            return {"triggerids": ["50"]}
        if method == "history.push":
            if self.push_errors:
                return {"response": "success", "data": [{"error": self.push_errors.pop(0)}]}
            self.trigger_value = "1" if p[0]["value"] == "0" else "0"
            return {"response": "success", "data": [{"itemid": "40"}]}
        if method == "problem.get":
            return self.problem_rows
        raise AssertionError(f"unexpected API call {method}")


def test_setup_creates_everything_once():
    api = FakeZabbix()
    created = zl.setup(api)
    assert len(created) == 4
    assert zl.setup(api) == []  # second run finds everything and creates nothing
    assert api.calls.count("host.create") == 1
    assert api.calls.count("trigger.create") == 1


def test_setup_fails_clearly_without_the_template():
    api = FakeZabbix()
    api.templates = {}
    with pytest.raises(zl.ZabbixError, match="template"):
        zl.setup(api)


def test_push_moves_the_trigger_to_problem_and_back():
    api = FakeZabbix()
    zl.setup(api)
    assert zl.trigger_state(api) == "ok"
    zl.push(api, 0)
    assert zl.trigger_state(api) == "problem"
    zl.push(api, 1)
    assert zl.trigger_state(api) == "ok"


def test_push_reports_a_rejected_value():
    api = FakeZabbix()
    zl.setup(api)
    api.push_errors = ["Item is not in the configuration cache yet"]
    with pytest.raises(zl.ZabbixError, match="rejected"):
        zl.push(api, 0)


@pytest.mark.parametrize(
    ("severities", "expected"),
    [([], zl.OK), (["1"], zl.OK), (["2", "1"], zl.WARNING), (["3"], zl.WARNING), (["4", "2"], zl.CRITICAL),
     (["5"], zl.CRITICAL)],
)
def test_problem_exit_codes_follow_the_worst_severity(severities, expected):
    api = FakeZabbix()
    zl.setup(api)
    api.problem_rows = [{"eventid": str(i), "name": f"p{i}", "severity": s, "clock": "1798000000"}
                        for i, s in enumerate(severities)]
    code, lines = zl.problems(api)
    assert code == expected
    assert len(lines) == len(severities)


def test_wait_for_retries_then_times_out(monkeypatch):
    monkeypatch.setattr(zl.time, "sleep", lambda _s: None)
    answers = iter([zl.ZabbixError("starting"), 0, 1700000000])

    def check():
        a = next(answers)
        if isinstance(a, Exception):
            raise a
        return a

    assert zl.wait_for(check, timeout=60, interval=0) == 1700000000
    with pytest.raises(zl.ZabbixError, match="timed out"):
        zl.wait_for(lambda: 0, timeout=0, interval=0, what="data")


def test_client_sends_bearer_token_and_surfaces_api_errors():
    seen = {}

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            seen[body["method"]] = self.headers.get("Authorization")
            if body["method"] == "user.login":
                reply = {"jsonrpc": "2.0", "result": "tok123", "id": body["id"]}
            else:
                reply = {"jsonrpc": "2.0", "id": body["id"],
                         "error": {"code": -32602, "message": "Invalid params.", "data": "No permissions."}}
            data = json.dumps(reply).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *args):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        api = zl.ZabbixAPI(f"http://127.0.0.1:{server.server_port}/api_jsonrpc.php", timeout=5)
        api.login("Admin", "secret")
        with pytest.raises(zl.ZabbixError, match="No permissions"):
            api.call("host.get", {})
    finally:
        server.shutdown()
    assert seen["user.login"] is None  # login must not send a token
    assert seen["host.get"] == "Bearer tok123"


def test_cli_reports_unknown_when_the_api_is_down(capsys):
    code = zl.main(["--url", "http://127.0.0.1:9/api_jsonrpc.php", "problems"])
    assert code == zl.UNKNOWN
    assert capsys.readouterr().out.startswith("UNKNOWN")
