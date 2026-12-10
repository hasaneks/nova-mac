# Security Policy

## Supported versions

| Version | Supported |
| --- | --- |
| 1.0.x | Yes |
| < 1.0 | No |

Security fixes land on `main` and ship in the next 1.0.x release.

## Reporting a vulnerability

Please **do not** open a public issue, discussion or pull request for a security problem.

Report it privately through GitHub's private vulnerability reporting:

**[github.com/hasaneks/nova-mac/security/advisories/new](https://github.com/hasaneks/nova-mac/security/advisories/new)**

Include what you can:

- the affected version and macOS version,
- what an attacker could do and what is needed (local access, network position, a crafted file…),
- steps to reproduce or a proof of concept,
- any suggested fix.

You can expect an acknowledgement within a few days. We will keep you updated in the advisory, agree on a disclosure date with you, and credit you in the release notes unless you prefer otherwise.

## Scope

Areas that matter most for Nova:

- secrets kept in the Keychain (smart home tokens, metrics API keys, health check headers),
- local network communication with smart home devices,
- the AI agent hook (`scripts/nova_agent_hook.py`) and the events it writes,
- Nova lock, face unlock and app curtains,
- the app uninstaller and storage cleanup (anything that could move the wrong files to the Trash),
- imported layout templates.

Nova lock and Standby are Nova windows, not the macOS lock screen; bypassing them with full access to an unlocked Mac is a known limitation, not a vulnerability.

## Güvenlik (Türkçe)

Güvenlik açıklarını herkese açık issue ile değil, GitHub'ın özel güvenlik bildirimi üzerinden bildir: [github.com/hasaneks/nova-mac/security/advisories/new](https://github.com/hasaneks/nova-mac/security/advisories/new). Desteklenen sürüm: 1.0.x.
