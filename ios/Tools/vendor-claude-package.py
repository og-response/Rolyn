#!/usr/bin/env python3
"""Copy ClaudeForFoundationModels into ios/Vendor with a lower deployment target.

Upstream declares iOS 27 for the whole package, so an app that also runs on
iOS 18 cannot link it. The copy marks every declaration of the bridge target as
iOS 27 only and lowers the platforms in Package.swift. Nothing else changes.

    git clone --branch 0.2.3 https://github.com/anthropics/ClaudeForFoundationModels.git /tmp/claude-package
    python3 ios/Tools/vendor-claude-package.py /tmp/claude-package
"""

import re
import shutil
import subprocess
import sys
from pathlib import Path

NAME = "ClaudeForFoundationModels"
TARGET = Path(__file__).resolve().parents[1] / "Vendor" / NAME
AVAILABLE = "@available(iOS 27.0, macCatalyst 27.0, macOS 27.0, *)"
DECLARATION = re.compile(
    r"^(?:(?:public|package|internal|fileprivate|private|final|indirect|nonisolated) )*"
    r"(?:struct|class|enum|actor|protocol|extension|func|let|var|typealias) "
)
MANIFEST = """// swift-tools-version: 6.2
// Copyright 2026 Anthropic PBC
// SPDX-License-Identifier: Apache-2.0
// Changed by Rolyn: lower platforms, no example and no test targets.

import PackageDescription

let package = Package(
  name: "ClaudeForFoundationModels",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [
    .library(name: "ClaudeForFoundationModels", targets: ["ClaudeForFoundationModels"])
  ],
  targets: [
    .target(name: "ClaudeAPI"),
    .target(name: "ClaudeForFoundationModels", dependencies: ["ClaudeAPI"]),
  ]
)
"""


def annotate(source: str) -> str:
    lines = source.split("\n")
    result = []
    for line in lines:
        if DECLARATION.match(line):
            index = len(result)
            while index and result[index - 1].startswith("@"):
                index -= 1
            result.insert(index, AVAILABLE)
        result.append(line)
    return "\n".join(result)


def main() -> None:
    upstream = Path(sys.argv[1]).resolve()
    version = subprocess.check_output(
        ["git", "-C", str(upstream), "describe", "--tags", "--exact-match"], text=True
    ).strip()
    if TARGET.exists():
        shutil.rmtree(TARGET)
    TARGET.mkdir(parents=True)
    shutil.copyfile(upstream / "LICENSE", TARGET / "LICENSE")
    shutil.copytree(upstream / "Sources", TARGET / "Sources", copy_function=shutil.copyfile)
    for path in sorted((TARGET / "Sources" / NAME).rglob("*.swift")):
        path.write_text(annotate(path.read_text()))
    (TARGET / "Package.swift").write_text(MANIFEST)
    (TARGET / "README.md").write_text(
        f"# {NAME} {version}\n\n"
        "Copy of https://github.com/anthropics/ClaudeForFoundationModels, Apache License 2.0.\n\n"
        "Rolyn runs on iOS 18 and upstream requires iOS 27 for the whole package. In this copy the\n"
        f"declarations in `Sources/{NAME}` are marked as iOS 27 only and `Package.swift` has\n"
        "lower platforms. Do not edit the files by hand: run `ios/Tools/vendor-claude-package.py`.\n"
    )


if __name__ == "__main__":
    main()
