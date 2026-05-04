---
name: local-core-guardian
description: Build, adapt, install, or troubleshoot a modular Windows guardian for critical local tools. Use when Codex needs to create health checks, guarded auto-start, supervisor recovery, remote restart allowlists, JSON status APIs, or check-only modules for CLI tools without exposing private paths or credentials.
---

# Local Core Guardian

Use this skill to create or maintain a conservative Windows guardian for important local tools.

The core pattern is: declare components in JSON, check their health, auto-start only allowed modules, rate-limit recovery, and expose safe JSON status/restart commands.

## Workflow

1. Classify each tool before writing scripts:
   - GUI app that should stay open: health check plus optional `autoStart=true`.
   - Background bot/service: health check plus cautious `autoStart=true`.
   - CLI tool: `autoStart=false`, `remoteRestart=false`, check command/version/config only.
   - Network/proxy tool: read-only status first; require explicit scope before changing proxy/TUN/DNS/profile/rules.
2. Start from `scripts/local-core-guardian.config.example.json`.
3. Replace placeholder module names, paths, ports, and command checks for the target machine.
4. Keep `healthy`, `autoStart`, and `remoteRestart` independent.
5. Run validation before enabling startup:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\local-core-guardian.ps1 -ConfigPath .\scripts\local-core-guardian.config.example.json -Once -NoStart
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\remote-restart-api.ps1 -ConfigPath .\scripts\local-core-guardian.config.example.json status-json
   ```
6. Install only after dry-run checks pass.

## Bundled Scripts

- `scripts/local-core-guardian.ps1`: generic module runner with JSON status, restart limits, memory guardrails, and check-only support.
- `scripts/local-core-guardian-supervisor.ps1`: watches the guardian process and restarts it if missing.
- `scripts/remote-restart-api.ps1`: emits `status-json`, `modules-json`, and guarded `restart-component-json`.
- `scripts/install-local-core-guardian-run-key.ps1`: installs HKCU Run startup entries.
- `scripts/uninstall-local-core-guardian-run-key.ps1`: removes HKCU Run entries.
- `scripts/install-local-core-guardian-task.ps1`: optional Scheduled Task installer.
- `scripts/uninstall-local-core-guardian-task.ps1`: removes the Scheduled Task.
- `scripts/local-core-guardian.config.example.json`: public example config with placeholder paths only.

## Safety Rules

- Never publish or paste real tokens, subscription URLs, node definitions, cookies, auth files, or raw logs.
- Never auto-start CLI sessions. Make CLI tools check-only unless the user explicitly asks for a wrapper service.
- Never enable remote restart by default. Use `remoteRestart=true` only for modules with a clear recovery contract.
- Always back up existing watchdog scripts before changing them.
- Prefer `enabled=false` over deleting a module while testing removals.
- Use `-NoStart` and remote `-DryRun` before a real stop/start.

## References

- Read `references/module-design.md` when designing a module config.
- Read `references/safety-boundaries.md` before adapting this to real machines.
