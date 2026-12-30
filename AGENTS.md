# Agents

Read what belongs to the part you change:

- Screens (`ios/Rolyn/Features/`, `ios/Rolyn/DesignSystem/`): `ios/DESIGN.md`.
- Olyn, the assistant: `ios/ASK.md`.
- Shared workspaces and CloudKit: `ios/SHARING.md`.
- Brands and logos: `ios/BRAND_CATALOG.md`.
- Release: `ios/TESTFLIGHT.md`. Generated files: `ios/Tools/REPRODUCIBILITY.md`.
- Pictures of the README: `ios/Tools/readme-pictures.py`, taken by `ReadmePicturesTests` with the invented records of `DemoData.swift`.

Use only invented names, amounts and shops in code, tests, documents and pictures.

The first commits are a map of the code. Each adds one part together with its tests; the message says what the part does, where to start and which parts it needs. `git log --reverse --oneline` lists the parts, `git log -- <path>` finds the one a file belongs to.

Run `ios/Tools/run-linux-checks.sh` on any system and the Xcode tests on a Mac.
