import json
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "healthcheck.sh"

pytestmark = pytest.mark.skipif(not Path("/proc/meminfo").exists(), reason="needs Linux /proc")


def run(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["bash", str(SCRIPT), *args], capture_output=True, text=True, timeout=60, check=False)


def test_help_exits_zero() -> None:
    result = run("-h")
    assert result.returncode == 0
    assert "Usage:" in result.stdout


def test_bad_option_is_usage_error() -> None:
    assert run("-z").returncode == 3


def test_bad_threshold_is_usage_error() -> None:
    assert run("-d", "eighty").returncode == 3


def test_text_output_has_result_line() -> None:
    result = run()
    assert result.returncode in (0, 1, 2)
    assert result.stdout.strip().splitlines()[-1].startswith("RESULT:")


def test_json_lines_are_valid() -> None:
    result = run("-j")
    lines = [json.loads(line) for line in result.stdout.strip().splitlines()]
    checks = {line["check"] for line in lines}
    assert "load" in checks and "memory" in checks
    assert all(line["level"] in {"OK", "WARN", "CRIT"} for line in lines)


def test_zero_disk_threshold_forces_critical() -> None:
    # Any mounted filesystem with >= 0% usage trips a 0% critical threshold
    result = run("-d", "0", "-D", "0", "-j")
    levels = [json.loads(line)["level"] for line in result.stdout.strip().splitlines()]
    assert "CRIT" in levels
    assert result.returncode == 2


@pytest.mark.skipif(shutil.which("openssl") is None, reason="needs openssl")
def test_unreachable_cert_endpoint_is_critical() -> None:
    result = run("-c", "127.0.0.1:1", "-j")
    cert = [json.loads(line) for line in result.stdout.strip().splitlines() if '"cert ' in line]
    assert cert and cert[0]["level"] == "CRIT"
