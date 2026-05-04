# Module Design

Design each component as a small declarative module.

## Required Fields

- `name`: stable id, lowercase with hyphens.
- `displayName`: human-readable label.
- `enabled`: whether the module participates in status checks.
- `autoStart`: whether the guardian may start it when unhealthy.
- `remoteRestart`: whether remote API callers may restart it.
- `checks`: one or more health checks.

## Check Kinds

Use these generic checks:

- `process`: check process name, optional executable path, optional command-line regex.
- `tcp-listener`: check one or more listening local ports.
- `file-exists`: check required files or directories.
- `command`: run a command and match exit code and optional output regex.
- `shortcut`: check Windows `.lnk` target and arguments.

All checks in a module must pass for the module to be healthy.

## Start Kinds

Use a `start` block only when `autoStart=true`.

- `process`: run an executable with optional arguments and working directory.
- `powershell`: run a PowerShell script with `-NoProfile -ExecutionPolicy Bypass`.

Do not use start blocks for check-only CLI modules.

## Recommended Policies

| Tool shape | `autoStart` | `remoteRestart` |
|---|---:|---:|
| GUI app that should stay open | true | optional |
| Background service or bot | true | optional after contract |
| CLI tool | false | false |
| Config-only dependency | false | false |
| Network/proxy app | true only after explicit scope | optional with dry-run |
