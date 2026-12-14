# Security policy

## Reporting security vulnerabilities

Please do not open public GitHub issues for security vulnerabilities. Use one of the following channels instead:

1. GitHub private vulnerability reporting (preferred): use the "Report a vulnerability" button on the Security tab.
1. Email: `security@deadband.dev`.

Please include the following where it applies:

- A description of the vulnerability.
- The affected components, such as the boot chain, the Buildroot overlay, the app interface, or the Nix build.
- The steps to reproduce it, if applicable.
- A proposed fix, which is optional.

The project aims to acknowledge a report within 7 business days, give an initial assessment within 14, and coordinate disclosure within 90 days of the report, or sooner once a fix ships.

## Scope

The project accepts reports for anything actionable in this repository: the project overlay and its configuration, the Nix build and `buildroot.lock`, and the release-signing tooling. Reports are accepted against `main` and `release/*`.

Dev mode runs owner-chosen code by design and usage of dev mode is out-of-scope. In scope: entering dev mode without the owner's consent, or anything that persists after dev mode is turned off.

Secure boot and board-level code live in the `modules/dbl-buildroot` submodule; report issues in that code to [dbl-buildroot](https://github.com/deadbandlabs/dbl-buildroot).

A request to update a pinned upstream component (Linux, U-Boot, TF-A, OP-TEE, Buildroot, RAUC) can be filed as a regular issue.

## Keys

This repository contains public certificates only. Never include private keys or credentials in a report.

## Safe harbour

The project welcomes good-faith security research. Please test only against your own devices and builds, avoid destroying data or violating privacy, and give maintainers a chance to fix an issue before going public. Reporters are credited in any resulting advisory unless they prefer to stay anonymous.
