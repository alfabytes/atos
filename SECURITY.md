# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `main` / `1.0.x` | Yes |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through GitHub Security Advisories:

- https://github.com/alfabytes/atos/security/advisories/new

Please include:
- A clear description of the vulnerability and potential impact
- Steps to reproduce or a minimal proof of concept
- Any suggested remediation, if known

You can expect an acknowledgment within a few days and coordinated disclosure once a fix is ready.

## Security Model Notes

- **Local data access:** ATOS reads `~/.t3/userdata/statev2.sqlite` (`SQLITE_OPEN_READONLY`) and `~/.codex/sessions/**/*.jsonl` locally on your machine.
- **Subprocess execution:** Invokes `agy` and `codex` CLIs via `Process` without shell interpolation (`executableURL` + argument array) with timeouts and bounded output buffers.
- **API provider feature flag:** Custom API balance tracking (`OpenRouter` / custom REST endpoints with Keychain storage) is currently disabled by default (`enableAPIProviders: false`).
