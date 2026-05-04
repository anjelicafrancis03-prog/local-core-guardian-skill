param(
    [string]$TaskName = "LocalCoreGuardian",
    [string]$TaskPath = "\LocalCoreGuardian\",
    [string]$GuardianScript = ".\local-core-guardian.ps1",
    [string]$ConfigPath = ".\local-core-guardian.config.example.json",
    [string]$LogDir = ".\logs\local-core-guardian",
    [switch]$RunNow
)

$ErrorActionPreference = "Stop"

function Resolve-PathForUse {
    param([string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $PSScriptRoot $Path)
}

$GuardianScript = Resolve-PathForUse $GuardianScript
$ConfigPath = Resolve-PathForUse $ConfigPath
$LogDir = Resolve-PathForUse $LogDir

if (-not (Test-Path -LiteralPath $GuardianScript)) { throw "Guardian script not found: $GuardianScript" }
if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "Config not found: $ConfigPath" }

$principalUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$GuardianScript`" -ConfigPath `"$ConfigPath`" -LogDir `"$LogDir`""
$action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $arguments
$trigger = New-ScheduledTaskTrigger -AtLogOn
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)
$principal = New-ScheduledTaskPrincipal -UserId $principalUser -LogonType Interactive -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -TaskPath $TaskPath `
    -Action $action `
    -Trigger $trigger `
    -Settings $settings `
    -Principal $principal `
    -Description "Runs a modular local core guardian after logon with conservative restart guardrails." `
    -Force | Out-Null

Write-Output "Installed scheduled task: $TaskPath$TaskName"

if ($RunNow) {
    Start-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath
    Write-Output "Started scheduled task: $TaskPath$TaskName"
}
