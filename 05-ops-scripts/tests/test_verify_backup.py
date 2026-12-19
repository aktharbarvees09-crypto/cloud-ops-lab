import json
from pathlib import Path

import pytest

import verify_backup as vb


def make_tree(root: Path, files: dict[str, bytes]) -> Path:
    for rel, content in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    return root


@pytest.fixture
def source(tmp_path: Path) -> Path:
    return make_tree(tmp_path / "src", {
        "a.txt": b"alpha",
        "docs/b.txt": b"bravo",
        "docs/deep/c.bin": bytes(range(256)) * 50,
        "cache/tmp.tmp": b"scratch",
    })


def copy_tree(src: Path, dest: Path) -> Path:
    for path in src.rglob("*"):
        if path.is_file():
            target = dest / path.relative_to(src)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(path.read_bytes())
    return dest


def test_identical_trees_pass(source: Path, tmp_path: Path) -> None:
    dest = copy_tree(source, tmp_path / "dest")
    assert vb.main(["compare", str(source), str(dest)]) == 0


def test_corrupted_file_is_reported(source: Path, tmp_path: Path) -> None:
    dest = copy_tree(source, tmp_path / "dest")
    (dest / "docs/b.txt").write_bytes(b"bravX")  # same size, different content
    result = vb.compare_manifests(vb.build_manifest(source), vb.build_manifest(dest))
    assert result.mismatched == ["docs/b.txt"]
    assert not result.ok


def test_missing_and_extra_files_are_reported(source: Path, tmp_path: Path) -> None:
    dest = copy_tree(source, tmp_path / "dest")
    (dest / "a.txt").unlink()
    (dest / "new.txt").write_bytes(b"unexpected")
    result = vb.compare_manifests(vb.build_manifest(source), vb.build_manifest(dest))
    assert result.missing == ["a.txt"]
    assert result.extra == ["new.txt"]
    assert vb.main(["compare", str(source), str(dest)]) == 1


def test_manifest_round_trip(source: Path, tmp_path: Path) -> None:
    manifest_path = tmp_path / "manifest.json"
    assert vb.main(["manifest", str(source), "-o", str(manifest_path)]) == 0
    data = json.loads(manifest_path.read_text())
    assert data["algorithm"] == "sha256"
    assert set(data["files"]) == {"a.txt", "docs/b.txt", "docs/deep/c.bin", "cache/tmp.tmp"}

    dest = copy_tree(source, tmp_path / "dest")
    assert vb.main(["check", str(manifest_path), str(dest)]) == 0

    (dest / "docs/deep/c.bin").write_bytes(b"truncated")
    assert vb.main(["check", str(manifest_path), str(dest)]) == 1


def test_ignore_patterns(source: Path, tmp_path: Path) -> None:
    dest = copy_tree(source, tmp_path / "dest")
    (dest / "cache/tmp.tmp").write_bytes(b"changed scratch file")
    assert vb.main(["compare", str(source), str(dest)]) == 1
    assert vb.main(["--ignore", "cache/*", "compare", str(source), str(dest)]) == 0


def test_json_output(source: Path, tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    dest = copy_tree(source, tmp_path / "dest")
    (dest / "a.txt").unlink()
    assert vb.main(["--json", "compare", str(source), str(dest)]) == 1
    payload = json.loads(capsys.readouterr().out)
    assert payload["ok"] is False
    assert payload["missing"] == ["a.txt"]


def test_missing_directory_is_an_error(tmp_path: Path) -> None:
    assert vb.main(["compare", str(tmp_path / "nope"), str(tmp_path)]) == 2


def test_invalid_manifest_is_an_error(tmp_path: Path) -> None:
    bad = tmp_path / "bad.json"
    bad.write_text('{"something": "else"}')
    assert vb.main(["check", str(bad), str(tmp_path)]) == 2


def test_large_file_hash_matches_hashlib(tmp_path: Path) -> None:
    import hashlib

    data = b"x" * (vb.CHUNK_SIZE * 3 + 17)  # spans several read chunks
    path = tmp_path / "big.bin"
    path.write_bytes(data)
    assert vb.sha256_file(path) == hashlib.sha256(data).hexdigest()
