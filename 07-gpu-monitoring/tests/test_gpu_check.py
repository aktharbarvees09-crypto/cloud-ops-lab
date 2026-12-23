import json
import os
import sys
import threading
import urllib.error
import urllib.request
from pathlib import Path

import pytest

import gpu_check as gc

FAKE = Path(__file__).with_name("fake_nvidia_smi.py")

LAPTOP = ("0, NVIDIA GeForce RTX 3060 Laptop GPU, GPU-0f1e2d3c-4b5a-6978-8091-a2b3c4d5e6f7, "
          "566.36, 46, 3, 210, 6144, 12.50, 80.00, [N/A]")
# Two data-centre GPUs: GPU 1 is hot, nearly out of memory and has an uncorrected ECC error
SERVER = ("0, NVIDIA A100-SXM4-80GB, GPU-aaaa, 560.35.03, 41, 87, 40960, 81920, 290.10, 400.00, 0\n"
          "1, NVIDIA A100-SXM4-80GB, GPU-bbbb, 560.35.03, 92, 99, 81000, 81920, 395.00, 400.00, 2\n")


@pytest.fixture
def fake_smi(monkeypatch):
    """Run the fake nvidia-smi through the real subprocess code path."""
    os.chmod(FAKE, 0o755)

    def use(output=None, exit_code=None):
        if output is not None:
            monkeypatch.setenv("FAKE_NVIDIA_SMI_OUTPUT", output)
        if exit_code is not None:
            monkeypatch.setenv("FAKE_NVIDIA_SMI_EXIT", str(exit_code))
        return str(FAKE)

    return use


def test_parse_handles_not_available_values():
    gpu = gc.parse_csv(LAPTOP)[0]
    assert gpu["index"] == 0
    assert gpu["name"] == "NVIDIA GeForce RTX 3060 Laptop GPU"
    assert gpu["temperature.gpu"] == 46
    assert gpu["ecc.errors.uncorrected.volatile.total"] is None  # consumer GPUs have no ECC


def test_parse_rejects_unexpected_output():
    with pytest.raises(gc.GpuQueryError) as err:
        gc.parse_csv("0, only, three")
    assert err.value.status == gc.UNKNOWN


def test_healthy_laptop_gpu_is_ok():
    report = gc.check_all(gc.parse_csv(LAPTOP), gc.Thresholds())
    assert report["status"] == gc.OK
    assert "OK GPU 0 NVIDIA GeForce RTX 3060 Laptop GPU: 46C" in gc.format_text(report)


def test_hot_full_gpu_with_ecc_errors_is_critical():
    report = gc.check_all(gc.parse_csv(SERVER), gc.Thresholds())
    assert report["status"] == gc.CRITICAL
    gpu0, gpu1 = report["gpus"]
    assert gpu0["status"] == gc.OK
    assert gpu1["status"] == gc.CRITICAL
    text = " ".join(gpu1["problems"])
    assert "temperature 92C" in text and "memory 99% used" in text and "2 uncorrected ECC" in text


@pytest.mark.parametrize(("temp", "expected"), [(79, gc.OK), (80, gc.WARNING), (90, gc.CRITICAL)])
def test_temperature_thresholds(temp, expected):
    gpu = gc.parse_csv(LAPTOP.replace(", 46,", f", {temp},"))[0]
    assert gc.evaluate(gpu, gc.Thresholds())[0] == expected


def test_missing_gpu_is_critical():
    report = gc.check_all(gc.parse_csv(LAPTOP), gc.Thresholds(), expect_gpus=2)
    assert report["status"] == gc.CRITICAL
    assert "expected 2" in report["problems"][0]


def test_nvidia_smi_not_installed_is_unknown(capsys):
    assert gc.main(["--nvidia-smi", "/nonexistent/nvidia-smi"]) == gc.UNKNOWN
    assert "not found" in capsys.readouterr().out


@pytest.mark.skipif(sys.platform == "win32", reason="the fake nvidia-smi is a script with a shebang")
def test_driver_failure_is_critical(fake_smi, capsys):
    assert gc.main(["--nvidia-smi", fake_smi(exit_code=9)]) == gc.CRITICAL
    assert "couldn't communicate with the NVIDIA driver" in capsys.readouterr().out


@pytest.mark.skipif(sys.platform == "win32", reason="the fake nvidia-smi is a script with a shebang")
def test_main_end_to_end_json(fake_smi, capsys):
    assert gc.main(["--nvidia-smi", fake_smi(output=SERVER), "--json"]) == gc.CRITICAL
    data = json.loads(capsys.readouterr().out)
    assert data["status"] == "CRITICAL"
    assert [g["status"] for g in data["gpus"]] == ["OK", "CRITICAL"]


def test_metrics_format_and_units():
    text = gc.render_metrics(gc.parse_csv(SERVER), gc.Thresholds(), expect_gpus=2)
    assert "gpu_up 1" in text and "gpu_count 2" in text and "gpu_expected_count 2" in text
    assert 'gpu_temperature_celsius{gpu="1",name="NVIDIA A100-SXM4-80GB",uuid="GPU-bbbb"} 92' in text
    assert 'gpu_utilization_ratio{gpu="0",name="NVIDIA A100-SXM4-80GB",uuid="GPU-aaaa"} 0.87' in text
    labels = 'gpu="0",name="NVIDIA A100-SXM4-80GB",uuid="GPU-aaaa"'
    assert f"gpu_memory_total_bytes{{{labels}}} {81920 * 1024 * 1024}" in text  # MiB converted to bytes
    assert 'gpu_health_status{gpu="1",name="NVIDIA A100-SXM4-80GB",uuid="GPU-bbbb"} 2' in text


def test_metrics_skip_values_the_gpu_does_not_report():
    text = gc.render_metrics(gc.parse_csv(LAPTOP), gc.Thresholds())
    assert "gpu_ecc_uncorrected_errors" not in text
    assert "gpu_power_draw_watts" in text


def test_metrics_when_query_fails():
    assert gc.render_metrics(None, gc.Thresholds()) == (
        "# HELP gpu_up 1 if nvidia-smi answered on this scrape, 0 if it failed.\n"
        "# TYPE gpu_up gauge\ngpu_up 0\n")


def test_label_values_are_escaped():
    assert gc._label('say "hi"\\') == 'say \\"hi\\"\\\\'


def test_metrics_server_serves_metrics_and_404s_elsewhere():
    server = gc.make_server(0, lambda: "gpu_up 1\n")
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        base = f"http://127.0.0.1:{server.server_port}"
        with urllib.request.urlopen(base + "/metrics", timeout=5) as resp:
            assert resp.read().decode() == "gpu_up 1\n"
            assert resp.headers["Content-Type"].startswith("text/plain; version=0.0.4")
        with pytest.raises(urllib.error.HTTPError) as err:
            urllib.request.urlopen(base + "/other", timeout=5)
        assert err.value.code == 404
        err.value.close()
    finally:
        server.shutdown()
        server.server_close()
