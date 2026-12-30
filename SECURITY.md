# Security policy

Fixes go into the `main` branch and the next release. Older releases do not get separate fixes.

## Report a vulnerability

Do not open a public issue. Use **[Report a vulnerability](https://github.com/og-response/Rolyn/security/advisories/new)** on GitHub; only the maintainer sees the report.

Say which part is affected, how to reproduce it and what an attacker gains. Use invented data: never send real statements, account numbers or keys.

## What is protected

- Financial data stays on the device and in the owner's private iCloud. There is no Rolyn server that stores it.
- Keys, certificates and provisioning profiles are never in the repository. Local values live in `ios/.env.local`, which git ignores.
