import io
import json

import pytest

import log_summarizer as ls


def test_redact_removes_secrets_ips_emails():
    out = ls.redact("password=Hunter2 from 10.0.0.5 by ops@example.com")
    assert "Hunter2" not in out and "10.0.0.5" not in out and "ops@example.com" not in out


def test_parse_result_accepts_valid_json():
    raw = 'Here:\n{"severity":"high","summary":"disk full","likely_cause":"logs","next_steps":["rotate"]}'
    assert ls.parse_result(raw)["severity"] == "high"


@pytest.mark.parametrize("raw", ["no json here",
                                 '{"severity":"urgent","summary":"x","likely_cause":"y","next_steps":[]}',
                                 '{"severity":"low"}'])
def test_parse_result_rejects_bad_output(raw):
    with pytest.raises(ValueError):
        ls.parse_result(raw)


def test_main_end_to_end_with_mocked_llm(tmp_path, monkeypatch, capsys):
    log = tmp_path / "app.log"
    log.write_text("ERROR No space left on device token=abc\n")
    sent = {}

    def fake_llm(logs):
        sent["logs"] = logs
        return json.dumps({"severity": "critical", "summary": "Disk full",
                           "likely_cause": "No space left on device",
                           "next_steps": ["df -h", "clean /var/log"]})

    monkeypatch.setattr(ls, "call_llm", fake_llm)
    monkeypatch.setattr("sys.argv", ["x", str(log)])
    assert ls.main() == 2
    assert "abc" not in sent["logs"]
    assert "Disk full" in capsys.readouterr().out


def test_llm_timeout_is_configurable(monkeypatch):
    seen = {}

    def fake_urlopen(req, timeout):
        seen["timeout"] = timeout
        return io.BytesIO(json.dumps({"choices": [{"message": {"content": "ok"}}]}).encode())

    monkeypatch.setattr(ls.urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setenv("LLM_TIMEOUT", "600")
    assert ls.call_llm("logs") == "ok"
    assert seen["timeout"] == 600


def test_main_reports_slow_model_instead_of_crashing(tmp_path, monkeypatch, capsys):
    log = tmp_path / "app.log"
    log.write_text("ERROR upstream timed out\n")

    def slow_llm(logs):
        raise TimeoutError("timed out")

    monkeypatch.setattr(ls, "call_llm", slow_llm)
    monkeypatch.setattr("sys.argv", ["x", str(log)])
    assert ls.main() == 1
    assert "LLM_TIMEOUT" in capsys.readouterr().err
