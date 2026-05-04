# Local Core Guardian Skill

Codex skill and reusable PowerShell templates for building a modular Windows guardian for important local tools.

The guardian reads a JSON module list, checks health, auto-starts only approved modules, rate-limits recovery, defers restarts under low memory, writes JSON status/logs, and exposes a small remote JSON API for status and allowlisted recovery.

## Contents

```text
skills/local-core-guardian/
  SKILL.md
  agents/openai.yaml
  scripts/
    local-core-guardian.ps1
    local-core-guardian-supervisor.ps1
    remote-restart-api.ps1
    local-core-guardian.config.example.json
    install-local-core-guardian-run-key.ps1
    uninstall-local-core-guardian-run-key.ps1
    install-local-core-guardian-task.ps1
    uninstall-local-core-guardian-task.ps1
  references/
    module-design.md
    safety-boundaries.md
docs/articles/
  local-core-guardian-skill-release.md
```

## Quick Validation

```powershell
python C:\Users\YOUR_USER\.codex\skills\.system\skill-creator\scripts\quick_validate.py .\skills\local-core-guardian

powershell -NoProfile -ExecutionPolicy Bypass -File .\skills\local-core-guardian\scripts\local-core-guardian.ps1 -ConfigPath .\skills\local-core-guardian\scripts\local-core-guardian.config.example.json -Once -NoStart

powershell -NoProfile -ExecutionPolicy Bypass -File .\skills\local-core-guardian\scripts\remote-restart-api.ps1 -ConfigPath .\skills\local-core-guardian\scripts\local-core-guardian.config.example.json modules-json
```

## Public Safety

This package intentionally uses placeholder paths only. Do not publish real machine paths, API keys, auth files, proxy subscriptions, logs, screenshots, or private runtime configs.

## Release Article

See `docs/articles/local-core-guardian-skill-release.md`.

## License

MIT.
