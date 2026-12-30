#!/usr/bin/env python3
"""Reject App Intent descriptions with words App Store processing refuses (ITMS-90626)."""
import re
import sys
from pathlib import Path

FORBIDDEN = ("apple", "iphone")
DESCRIPTION = re.compile(r'IntentDescription\(\s*"((?:[^"\\]|\\.)*)"', re.S)


def problems(root):
    found = []
    for path in sorted(Path(root).rglob("*.swift")):
        for text in DESCRIPTION.findall(path.read_text(encoding="utf-8")):
            for word in FORBIDDEN:
                if word in text.lower():
                    found.append(f"{path}: App Intent description cannot contain '{word}': {text}")
    return found


if __name__ == "__main__":
    issues = problems(sys.argv[1])
    print("\n".join(issues), file=sys.stderr)
    sys.exit(1 if issues else 0)
