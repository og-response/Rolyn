// swift-tools-version: 6.2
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
