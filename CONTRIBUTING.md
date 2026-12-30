# Contributing to Rolyn

Bug reports, ideas and pull requests are welcome.

## Before you write code

Open an issue first if the change adds a screen, a dependency or a permission. Small fixes can go straight to a pull request.

## Pull requests

- One pull request does one thing. Describe what a person will notice.
- Add a test for new behaviour and for every fixed bug.
- For a change of a screen, attach a picture before and after, light and dark. Follow [ios/DESIGN.md](ios/DESIGN.md).
- Write the interface and the documentation in English. Names of shops and search words may be in other languages.
- Run `ios/Tools/run-linux-checks.sh` and the tests in Xcode.

**Invented data only.** Never put real purchases, statements, names, account numbers or keys into code, tests, pictures or issues.

## Commits

One commit adds or changes one thing, and the project builds after it. The title is `type(area): what it does`, with the type `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci` or `chore`. The body says what a reader cannot see in the diff.

## Licence of your change

Rolyn is under the [GNU GPL 3.0](LICENSE). By opening a pull request you release your change under the same licence and allow the maintainer to publish it in the App Store version of Rolyn.

Report security problems as [SECURITY.md](SECURITY.md) says, not in an issue.
