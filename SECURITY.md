# Security policy

Hecate is pre-release software; no version is supported for production use yet.

Once releases begin, the latest minor version receives security fixes.

## Reporting a vulnerability

Report vulnerabilities privately, through
[GitHub Security Advisories](https://github.com/hecate-framework/hecate/security/advisories/new)
on this repository, or by email to <theandre.bourry@ik.me>.
Do not open public issues for security problems.

Include the affected package and version, a description of the impact, and steps or a
test that reproduce it.

## What to expect

- We acknowledge a report within 7 days.
- We assess it and tell you whether we consider it a vulnerability within 14 days.
- We aim to publish a fix within 90 days of the report, sooner for severe vulnerabilities.
- Coordinated disclosure: we publish an advisory, crediting you if you wish, when the fix
  is released, and ask you not to disclose the vulnerability before then. If a fix needs
  more than 90 days, we agree a new disclosure date with you.

## Findings of automated tools

The findings of the security tools on `main` and on release branches are reported to GitHub code scanning, visible to
maintainers only; logs and artefacts give no detail of them. A pull request fails only for the findings it introduces. No
release is made while a finding of high or critical severity is open. A memory or resource leak that an outsider can trigger
is handled as a vulnerability. The rule, and the workflows that do not follow it yet, are in
[automation.md](docs/architecture/automation.md#security-findings).

## Scope

Vulnerabilities in the packages of this repository, in the `hecate` executable, in the
published rocks and images, and in the release automation. Vulnerabilities in third-party
dependencies are fixed by updating them (see `THIRD_PARTY_NOTICES` and `deny.toml`);
report those upstream too.
