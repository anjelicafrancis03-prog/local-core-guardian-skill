param(
    [string]$GuardianScript = ".\local-core-guardian.ps1",
    [string]$ConfigPath = ".\local-core-guardian.config.example.json",
    [string]$LogDir = ".\logs\local-core-guardian",
    [string]$DisableFile = ".\local-core-guardian.disable",
    [int]$IntervalSeconds = 60,
    [int]$MaxStartsPerHour = 6,
    [switch]$Once,
    [switch]$NoStart
)

$ErrorActionPreference = "Continue"

function Resolve-PathForUse {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $PSScriptRoot $Path)
}

$GuardianScript = Resolve-PathForUse $GuardianScript
$ConfigPath = Resolve-PathForUse $ConfigPath
$LogDir = Resolve-PathForUse $LogDir
$DisableFile = Resolve-PathForUse $DisableFile
$LogPath = Join-Path $LogDir "supervisor.jsonl"
$StatePath = Join-Path $LogDir "supervisor-state.json"

function Ensure-LogDir {
    if (-not (Test-Path -LiteralPath $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
}

function Get-NowIso { return (Get-Date).ToString("o") }

function Write-SupervisorLog {
    param([string]$Level, [string]$Event, [object]$Data)
    Ensure-LogDir
    ([ordered]@{ ts = Get-NowIso; level = $Level; event = $Event; data = $Data } |
        ConvertTo-Json -Depth 8 -Compress) | Add-Content -LiteralPath $LogPath -Encoding UTF8
}

function Read-State {
    Ensure-LogDir
    if (Test-Path -LiteralPath $StatePath) {
        try {
            $state = Get-Content -LiteralPath $StatePath -Encoding UTF8 -Raw | ConvertFrom-Json
            if ($null -eq $state.restartHistory) { $state | Add-Member -NotePropertyName restartHistory -NotePropertyValue @() -Force }
            return $state
        } catch {
            Write-SupervisorLog -Level "warn" -Event "state_reset" -Data @{ error = $_.Exception.Message }
        }
    }
    return [pscustomobject]@{ restartHistory = @(); lastAction = $null }
}

function Save-State {
    param([object]$State)
    Ensure-LogDir
    ($State | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $StatePath -Encoding UTF8
}

function Get-GuardianProcesses {
    $self = $PID
    $items = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue
    return @($items | Where-Object {
        $_.ProcessId -ne $self -and
        $_.CommandLine -like "*$GuardianScript*" -and
        $_.CommandLine -notlike "*-Command*"
    })
}

function Start-Guardian {
    param([switch]$DryRun)
    if (-not (Test-Path -LiteralPath $GuardianScript)) {
        return [ordered]@{ ok = $false; error = "Guardian script not found."; guardian = $GuardianScript }
    }
    if ($DryRun) { return [ordered]@{ ok = $true; dryRun = $true; guardian = $GuardianScript } }
    try {
        Start-Process -FilePath "powershell.exe" -ArgumentList @(
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-WindowStyle", "Hidden",
            "-File", $GuardianScript,
            "-ConfigPath", $ConfigPath,
            "-LogDir", $LogDir,
            "-DisableFile", $DisableFile
        ) -WindowStyle Hidden
        return [ordered]@{ ok = $true; guardian = $GuardianScript }
    } catch {
        return [ordered]@{ ok = $false; error = $_.Exception.Message; guardian = $GuardianScript }
    }
}

function Invoke-SupervisorCycle {
    $state = Read-State
    $guardian = @(Get-GuardianProcesses)
    $now = Get-Date

    if (Test-Path -LiteralPath $DisableFile) {
        $state.lastAction = "disabled"
        Save-State $state
        Write-SupervisorLog -Level "info" -Event "disabled" -Data @{ disableFile = $DisableFile; guardianCount = $guardian.Count }
        return
    }

    if ($guardian.Count -gt 0) {
        $state.lastAction = "guardian_healthy"
        Save-State $state
        if ($Once) { Write-SupervisorLog -Level "info" -Event "guardian_healthy_once" -Data @{ processIds = @($guardian | ForEach-Object { $_.ProcessId }) } }
        return
    }

    $history = @($state.restartHistory | Where-Object { try { ([datetime]$_) -gt $now.AddHours(-1) } catch { $false } })
    if ($history.Count -ge $MaxStartsPerHour) {
        $state.restartHistory = $history
        $state.lastAction = "rate_limited"
        Save-State $state
        Write-SupervisorLog -Level "error" -Event "rate_limited" -Data @{ startsInLastHour = $history.Count }
        return
    }

    $start = Start-Guardian -DryRun:$NoStart
    if ([bool]$start.ok) {
        $history += $now.ToString("o")
        $state.restartHistory = $history
        $state.lastAction = if ($NoStart) { "would_start_guardian" } else { "started_guardian" }
        Save-State $state
        Write-SupervisorLog -Level "info" -Event "guardian_start_requested" -Data @{ start = $start }
    } else {
        $state.restartHistory = $history
        $state.lastAction = "start_failed"
        Save-State $state
        Write-SupervisorLog -Level "error" -Event "guardian_start_failed" -Data @{ start = $start }
    }
}

Ensure-LogDir
$created = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\LocalCoreGuardianSupervisor", [ref]$created)
if (-not $created) {
    Write-SupervisorLog -Level "info" -Event "already_running" -Data @{ pid = $PID }
    exit 0
}

Write-SupervisorLog -Level "info" -Event "supervisor_started" -Data @{ guardianScript = $GuardianScript; configPath = $ConfigPath; once = [bool]$Once; noStart = [bool]$NoStart }

while ($true) {
    Invoke-SupervisorCycle
    if ($Once) { break }
    Start-Sleep -Seconds $IntervalSeconds
}
