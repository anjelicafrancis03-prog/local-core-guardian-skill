param(
    [string]$Name = "LocalCoreGuardian",
    [string]$SupervisorName = "LocalCoreGuardianSupervisor",
    [string]$GuardianScript = ".\local-core-guardian.ps1",
    [string]$SupervisorScript = ".\local-core-guardian-supervisor.ps1",
    [string]$ConfigPath = ".\local-core-guardian.config.example.json",
    [string]$LogDir = ".\logs\local-core-guardian"
)

$ErrorActionPreference = "Stop"

function Resolve-PathForUse {
    param([string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $PSScriptRoot $Path)
}

$GuardianScript = Resolve-PathForUse $GuardianScript
$SupervisorScript = Resolve-PathForUse $SupervisorScript
$ConfigPath = Resolve-PathForUse $ConfigPath
$LogDir = Resolve-PathForUse $LogDir

if (-not (Test-Path -LiteralPath $GuardianScript)) { throw "Guardian script not found: $GuardianScript" }
if (-not (Test-Path -LiteralPath $SupervisorScript)) { throw "Supervisor script not found: $SupervisorScript" }
if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "Config not found: $ConfigPath" }

$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$guardianCommand = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$GuardianScript`" -ConfigPath `"$ConfigPath`" -LogDir `"$LogDir`""
$supervisorCommand = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SupervisorScript`" -GuardianScript `"$GuardianScript`" -ConfigPath `"$ConfigPath`" -LogDir `"$LogDir`""

New-Item -Path $runKey -Force | Out-Null
Set-ItemProperty -Path $runKey -Name $Name -Value $guardianCommand
Set-ItemProperty -Path $runKey -Name $SupervisorName -Value $supervisorCommand

Write-Output "Installed HKCU Run entry: $Name"
Write-Output $guardianCommand
Write-Output "Installed HKCU Run entry: $SupervisorName"
Write-Output $supervisorCommand
