"""Run the KQL queries in kql/ against sample data in the Kusto emulator (Azure Data Explorer's
query engine in a Docker container) and check that each returns exactly the expected rows.

The sample tables use the same column names as the Log Analytics tables the queries are written
for (Perf, Heartbeat, SigninLogs, AppServiceHTTPLogs, AzureActivity). Times are relative to now,
so the time filters in the queries are tested too.

Run with KUSTO_URL set, for example: KUSTO_URL=http://localhost:8080 python -m pytest tests/test_lab12_kql.py
"""

import json
import os
import urllib.error
import urllib.request
from pathlib import Path

import pytest

LAB = Path(__file__).resolve().parent.parent
URL = os.environ.get("KUSTO_URL")
DB = "Lab12"
pytestmark = pytest.mark.skipif(not URL, reason="KUSTO_URL is not set (start the Kusto emulator first)")

TABLES = {
    "Perf": "TimeGenerated:datetime, Computer:string, ObjectName:string, CounterName:string, "
    "InstanceName:string, CounterValue:real",
    "Heartbeat": "TimeGenerated:datetime, Computer:string",
    "SigninLogs": "TimeGenerated:datetime, UserPrincipalName:string, IPAddress:string, ResultType:string",
    "AppServiceHTTPLogs": "TimeGenerated:datetime, CsUriStem:string, ScStatus:int, TimeTaken:int",
    "AzureActivity": "TimeGenerated:datetime, Caller:string, ResourceGroup:string, OperationNameValue:string, "
    "_ResourceId:string",
}

# Query-based ingestion: each line appends generated rows to a table.
CPU = 'ObjectName = "Processor", CounterName = "% Processor Time", InstanceName = "_Total"'
SAMPLE_DATA = [
    # web-01 is busy now, db-01 is quiet, app-01 was busy two hours ago (outside the window)
    f".set-or-append Perf <| range i from 0 to 9 step 1 | extend TimeGenerated = ago(1m) - i * 1m, "
    f'Computer = "web-01", {CPU}, CounterValue = 90.0 + i | project-away i',
    f".set-or-append Perf <| range i from 0 to 9 step 1 | extend TimeGenerated = ago(1m) - i * 1m, "
    f'Computer = "db-01", {CPU}, CounterValue = 35.0 | project-away i',
    f".set-or-append Perf <| range i from 0 to 9 step 1 | extend TimeGenerated = ago(2h) - i * 1m, "
    f'Computer = "app-01", {CPU}, CounterValue = 97.0 | project-away i',
    # web-01 reports every minute; db-01 stopped 20 minutes ago; old-01 stopped 3 days ago
    ".set-or-append Heartbeat <| range i from 0 to 30 step 1 | extend TimeGenerated = ago(30s) - i * 1m, "
    'Computer = "web-01" | project-away i',
    ".set-or-append Heartbeat <| range i from 0 to 30 step 1 | extend TimeGenerated = ago(20m) - i * 1m, "
    'Computer = "db-01" | project-away i',
    ".set-or-append Heartbeat <| range i from 0 to 5 step 1 | extend TimeGenerated = ago(3d) - i * 1m, "
    'Computer = "old-01" | project-away i',
    # alice: 12 failures from one IP in 2 minutes; bob: 3 failures; carol: 6 successes
    ".set-or-append SigninLogs <| range i from 0 to 11 step 1 | extend TimeGenerated = bin(ago(15m), 10m) + i * 10s, "
    'UserPrincipalName = "alice@example.com", IPAddress = "203.0.113.7", ResultType = "50126" | project-away i',
    ".set-or-append SigninLogs <| range i from 0 to 2 step 1 | extend TimeGenerated = ago(5m) - i * 10s, "
    'UserPrincipalName = "bob@example.com", IPAddress = "198.51.100.4", ResultType = "50126" | project-away i',
    ".set-or-append SigninLogs <| range i from 0 to 5 step 1 | extend TimeGenerated = ago(5m) - i * 10s, "
    'UserPrincipalName = "carol@example.com", IPAddress = "192.0.2.10", ResultType = "0" | project-away i',
    # a healthy window 40 minutes ago (100 fast requests), a bad one 20 minutes ago (20 of 100 fail)
    ".set-or-append AppServiceHTTPLogs <| range i from 0 to 99 step 1 | extend TimeGenerated = bin(ago(40m), 5m) + 1m, "
    'CsUriStem = "/", ScStatus = toint(200), TimeTaken = toint(40) | project-away i',
    ".set-or-append AppServiceHTTPLogs <| range i from 0 to 99 step 1 | extend TimeGenerated = bin(ago(20m), 5m) + 1m, "
    'CsUriStem = "/", ScStatus = toint(iff(i < 20, 503, 200)), TimeTaken = toint(60) | project-away i',
    # three denied changes by dev@ in rg-lab12 today, one allowed change, one deny two days ago
    ".set-or-append AzureActivity <| range i from 0 to 2 step 1 | extend TimeGenerated = ago(2h) - i * 1m, "
    'Caller = "dev@example.com", ResourceGroup = "rg-lab12", '
    'OperationNameValue = "MICROSOFT.AUTHORIZATION/POLICIES/DENY/ACTION", '
    '_ResourceId = strcat("/subscriptions/x/resourcegroups/rg-lab12/providers/storage/st", i) '
    "| project-away i",
    '.set-or-append AzureActivity <| print TimeGenerated = ago(1h), Caller = "ops@example.com", '
    'ResourceGroup = "rg-lab12", '
    'OperationNameValue = "Microsoft.Web/sites/write", _ResourceId = "/subscriptions/x/resourcegroups/rg-lab12/app"',
    '.set-or-append AzureActivity <| print TimeGenerated = ago(2d), Caller = "old@example.com", '
    'ResourceGroup = "rg-old", '
    'OperationNameValue = "Microsoft.Authorization/policies/deny/action", _ResourceId = "/subscriptions/x/old"',
]


def call(endpoint: str, csl: str, db: str | None = DB) -> dict:
    body = json.dumps({"db": db, "csl": csl} if db else {"csl": csl}).encode()
    request = urllib.request.Request(
        f"{URL}/v1/rest/{endpoint}", data=body, headers={"Content-Type": "application/json"}, method="POST"
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:  # the local Kusto emulator
            return json.load(response)
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")[:600]
        raise AssertionError(f"Kusto refused: {csl[:200]}\n{detail}") from None


def rows(result: dict) -> list[dict]:
    table = result["Tables"][0]
    names = [c["ColumnName"] for c in table["Columns"]]
    return [dict(zip(names, row, strict=True)) for row in table["Rows"]]


def run(query_file: str) -> list[dict]:
    query = (LAB / "kql" / query_file).read_text()
    return rows(call("query", query))


@pytest.fixture(scope="module", autouse=True)
def sample_data():
    databases = [r["DatabaseName"] for r in rows(call("mgmt", ".show databases", db=None))]
    if DB not in databases:
        call("mgmt", f'.create database {DB} persist (@"/kustodata/dbs/{DB}/md", @"/kustodata/dbs/{DB}/data")', db=None)
    for table, schema in TABLES.items():
        call("mgmt", f".drop table {table} ifexists")
        call("mgmt", f".create table {table} ({schema})")
    for command in SAMPLE_DATA:
        call("mgmt", command)


def test_high_cpu_finds_only_the_busy_server():
    found = run("high_cpu.kql")
    assert [r["Computer"] for r in found] == ["web-01"]
    assert found[0]["AvgCpu"] == pytest.approx(94.5)
    assert found[0]["Samples"] == 10


def test_missing_heartbeat_finds_the_silent_server_but_not_the_decommissioned_one():
    found = run("missing_heartbeat.kql")
    assert [r["Computer"] for r in found] == ["db-01"]
    assert 19 <= found[0]["MinutesSilent"] <= 21


def test_failed_signins_flag_password_guessing_only():
    found = run("failed_signins.kql")
    assert {(r["UserPrincipalName"], r["IPAddress"]) for r in found} == {("alice@example.com", "203.0.113.7")}
    assert sum(r["Failures"] for r in found) == 12


def test_app_errors_report_the_bad_window_only():
    found = run("app_errors.kql")
    assert len(found) == 1
    assert found[0]["Requests"] == 100
    assert found[0]["ServerErrors"] == 20
    assert found[0]["ErrorRatePct"] == pytest.approx(20.0)


def test_policy_denies_are_grouped_by_caller():
    found = run("policy_denies.kql")
    assert [(r["Caller"], r["ResourceGroup"], r["Denied"]) for r in found] == [("dev@example.com", "rg-lab12", 3)]
    resources = found[0]["Resources"]
    assert len(json.loads(resources) if isinstance(resources, str) else resources) == 3
