#!/usr/bin/env python3
"""Fail if app Swift still uses Dictionary(uniqueKeysWithValues:).

That initializer traps when CloudKit or a second workspace repeats an id,
which once crashed the app at launch. Use Dictionary(first:) for Identifiable rows or
Dictionary(keepingFirst:) for other pairs.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "ios" / "Rolyn"
NEEDLE = "uniqueKeysWithValues"
FIX = (
    "uniqueKeysWithValues traps when CloudKit or a second workspace repeats "
    "an id. Use Dictionary(first:) for Identifiable rows "
    "or Dictionary(keepingFirst:) for other pairs."
)


def app_swift_files(root: Path = APP) -> list[Path]:
    return sorted(path for path in root.rglob("*.swift") if path.is_file())


def hits_in(text: str) -> list[tuple[int, str]]:
    found = []
    for number, line in enumerate(text.splitlines(), 1):
        if NEEDLE in line:
            found.append((number, line.rstrip()))
    return found


def scan(root: Path = APP) -> list[str]:
    errors = []
    for path in app_swift_files(root):
        for number, line in hits_in(path.read_text()):
            rel = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path
            errors.append(f"{rel}:{number}: {FIX}\n    {line.strip()}")
    return errors


def main() -> int:
    errors = scan()
    if not errors:
        return 0
    print("\n".join(errors), file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
