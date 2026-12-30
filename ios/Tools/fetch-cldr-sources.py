#!/usr/bin/env python3
"""Downloads the CLDR files that build_emoji_keywords.py reads.

The commit and the SHA-256 of every file come from cldr-source.lock.json. A file
with another hash is not written.
"""
import hashlib
import json
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = "https://raw.githubusercontent.com/unicode-org/cldr-json"


def fetch(lock: dict, target: Path) -> int:
    count = 0
    for locale, entry in lock["localeFiles"].items():
        path = target / entry["path"]
        if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() == entry["sha256"]:
            continue
        with urllib.request.urlopen(f"{RAW}/{lock['revision']}/{entry['path']}", timeout=60) as response:
            content = response.read()
        actual = hashlib.sha256(content).hexdigest()
        if actual != entry["sha256"]:
            raise SystemExit(f"CLDR {locale} hash mismatch: expected {entry['sha256']}, found {actual}")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        count += 1
    return count


if __name__ == "__main__":
    pins = json.loads((ROOT / "Tools/cldr-source.lock.json").read_text(encoding="utf-8"))
    print(f"downloaded {fetch(pins, ROOT / pins['localRoot'])} files", file=sys.stderr)
