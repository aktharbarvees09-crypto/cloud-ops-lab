#!/usr/bin/env python3
"""Verify that a backup or data migration copied every file intact.

Compares file trees by SHA-256 checksum, so it catches files that are missing,
unexpected, or silently corrupted, not just files with a different size.

Usage:
  verify_backup.py manifest SOURCE_DIR -o manifest.json   # record checksums before the copy
  verify_backup.py compare  SOURCE_DIR DEST_DIR           # compare two trees directly
  verify_backup.py check    MANIFEST.json DEST_DIR        # check a copy against a saved manifest

Options:
  --ignore GLOB   skip matching paths (repeatable), e.g. --ignore '*.tmp' --ignore 'cache/*'
  --json          print the result as JSON

Exit codes: 0 = identical, 1 = differences found, 2 = usage or I/O error.
"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
import sys
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from pathlib import Path

CHUNK_SIZE = 1024 * 1024  # read files 1 MiB at a time so large files do not fill memory


@dataclass
class FileEntry:
    size: int
    sha256: str


@dataclass
class Result:
    checked: int = 0
    missing: list[str] = field(default_factory=list)      # in source, not in destination
    extra: list[str] = field(default_factory=list)        # in destination, not in source
    mismatched: list[str] = field(default_factory=list)   # present in both, content differs

    @property
    def ok(self) -> bool:
        return not (self.missing or self.extra or self.mismatched)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(CHUNK_SIZE):
            digest.update(chunk)
    return digest.hexdigest()


def is_ignored(rel_path: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatch(rel_path, pattern) for pattern in patterns)


def build_manifest(root: Path, ignore: list[str] | None = None) -> dict[str, FileEntry]:
    """Return {relative/posix/path: FileEntry} for every regular file under root."""
    ignore = ignore or []
    if not root.is_dir():
        raise NotADirectoryError(f"not a directory: {root}")
    manifest: dict[str, FileEntry] = {}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(filenames):
            full = Path(dirpath) / name
            if full.is_symlink() or not full.is_file():
                continue
            rel = full.relative_to(root).as_posix()
            if is_ignored(rel, ignore):
                continue
            manifest[rel] = FileEntry(size=full.stat().st_size, sha256=sha256_file(full))
    return manifest


def compare_manifests(source: dict[str, FileEntry], dest: dict[str, FileEntry]) -> Result:
    result = Result()
    result.missing = sorted(set(source) - set(dest))
    result.extra = sorted(set(dest) - set(source))
    for rel in sorted(set(source) & set(dest)):
        result.checked += 1
        if source[rel].size != dest[rel].size or source[rel].sha256 != dest[rel].sha256:
            result.mismatched.append(rel)
    return result


def save_manifest(manifest: dict[str, FileEntry], root: Path, out: Path) -> None:
    payload = {
        "created_utc": datetime.now(UTC).isoformat(timespec="seconds"),
        "source": str(root),
        "algorithm": "sha256",
        "files": {rel: asdict(entry) for rel, entry in manifest.items()},
    }
    out.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n")


def load_manifest(path: Path, ignore: list[str] | None = None) -> dict[str, FileEntry]:
    ignore = ignore or []
    data = json.loads(path.read_text())
    if data.get("algorithm") != "sha256" or "files" not in data:
        raise ValueError(f"{path} is not a manifest written by this tool")
    return {
        rel: FileEntry(size=int(entry["size"]), sha256=str(entry["sha256"]))
        for rel, entry in data["files"].items()
        if not is_ignored(rel, ignore)
    }


def print_result(result: Result, as_json: bool) -> None:
    if as_json:
        print(json.dumps({"ok": result.ok, **asdict(result)}, indent=2))
        return
    print(f"Files compared: {result.checked}")
    for label, items in (("MISSING in destination", result.missing),
                         ("EXTRA in destination", result.extra),
                         ("CONTENT MISMATCH", result.mismatched)):
        if items:
            print(f"{label} ({len(items)}):")
            for item in items:
                print(f"  {item}")
    print("RESULT: OK - destination matches source" if result.ok else "RESULT: DIFFERENCES FOUND")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Verify backups and migrations with SHA-256 checksums.")
    parser.add_argument("--ignore", action="append", default=[], metavar="GLOB", help="skip matching paths")
    parser.add_argument("--json", action="store_true", help="print the result as JSON")
    sub = parser.add_subparsers(dest="command", required=True)

    p_manifest = sub.add_parser("manifest", help="write a checksum manifest of SOURCE_DIR")
    p_manifest.add_argument("source", type=Path)
    p_manifest.add_argument("-o", "--output", type=Path, required=True)

    p_compare = sub.add_parser("compare", help="compare SOURCE_DIR with DEST_DIR")
    p_compare.add_argument("source", type=Path)
    p_compare.add_argument("dest", type=Path)

    p_check = sub.add_parser("check", help="check DEST_DIR against a saved manifest")
    p_check.add_argument("manifest", type=Path)
    p_check.add_argument("dest", type=Path)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    try:
        if args.command == "manifest":
            manifest = build_manifest(args.source, args.ignore)
            save_manifest(manifest, args.source, args.output)
            total = sum(entry.size for entry in manifest.values())
            print(f"Wrote {len(manifest)} entries ({total} bytes) to {args.output}")
            return 0
        if args.command == "compare":
            source = build_manifest(args.source, args.ignore)
        else:
            source = load_manifest(args.manifest, args.ignore)
        dest = build_manifest(args.dest, args.ignore)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    result = compare_manifests(source, dest)
    print_result(result, args.json)
    return 0 if result.ok else 1


if __name__ == "__main__":
    sys.exit(main())
