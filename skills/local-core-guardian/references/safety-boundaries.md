# Safety Boundaries

## Private Data

Do not publish or log:

- API keys, auth tokens, cookies, refresh tokens, or session files.
- Proxy subscription URLs, node definitions, UUIDs, passwords, private keys, or controller secrets.
- Full user paths from a real machine unless intentionally anonymized.
- Raw application logs that may contain target domains, account identifiers, or internal URLs.

## Operational Boundaries

- Guardian scripts should recover missing processes, not diagnose every application-level failure.
- Remote restart should be allowlisted and dry-run tested.
- Low-memory guardrails should defer restarts instead of making resource pressure worse.
- Use a disable flag so the operator can pause the guardian quickly.
- Keep backups of previous scripts and configs before editing a live watchdog.

## Public Packaging

For a public repository:

- Use placeholder paths such as `C:\Tools\ExampleApp\app.exe`.
- Ship example config, not the operator's live config.
- Ship redacted docs and generic lessons only.
- Keep private deployment notes in a private repository if needed.
