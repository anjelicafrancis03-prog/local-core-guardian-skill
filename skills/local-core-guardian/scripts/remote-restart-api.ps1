param(
    [ValidateSet("status-json", "modules-json", "restart-component-json")]
    [string]$Command = "status-json",
    [string]$ComponentName = "",
    [string]$ConfigPath = ".\local-core-guardian.config.example.json",
    [string]$GuardianScript = ".\local-core-guardian.ps1",
    [string]$LogDir = ".\logs\local-core-guardian",
    [switch]$DryRun
)

$ErrorActionPreference = "Continue"

function Resolve-PathForUse {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $PSScriptRoot $Path)
}

$ConfigPath = Resolve-PathForUse $ConfigPath
$GuardianScript = Resolve-PathForUse $GuardianScript
$LogDir = Resolve-PathForUse $LogDir
$StatusPath = Join-Path $LogDir "status.json"
$ApiLogPath = Join-Path $LogDir "remote-api.jsonl"

function Ensure-LogDir {
    if (-not (Test-Path -LiteralPath $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
}

function Get-NowIso { return (Get-Date).ToString("o") }

function Out-Json {
    param([object]$Value)
    $Value | ConvertTo-Json -Depth 14 -Compress
}

function Write-ApiLog {
    param([string]$Event, [object]$Data)
    Ensure-LogDir
    ([ordered]@{ ts = Get-NowIso; event = $Event; data = $Data } |
        ConvertTo-Json -Depth 10 -Compress) | Add-Content -LiteralPath $ApiLogPath -Encoding UTF8
}

function Read-Config {
    if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "Config not found: $ConfigPath" }
    return (Get-Content -LiteralPath $ConfigPath -Encoding UTF8 -Raw | ConvertFrom-Json)
}

function Get-Value {
    param([object]$Object, [string]$Name, [object]$Default = $null)
    if ($null -ne $Object -and $Object.PSObject.Properties.Name -contains $Name -and $null -ne $Object.$Name) {
        return $Object.$Name
    }
    return $Default
}

function Get-Bool {
    param([object]$Object, [string]$Name, [bool]$Default = $false)
    $value = Get-Value -Object $Object -Name $Name -Default $null
    if ($null -eq $value) { return $Default }
    if ($value -is [bool]) { return [bool]$value }
    return ([string]$value) -match '^(1|true|yes)$'
}

function Get-Modules {
    $config = Read-Config
    return @($config.components)
}

function Get-ModuleSummaries {
    return @(Get-Modules | ForEach-Object {
        [ordered]@{
            name = [string](Get-Value $_ "name" "")
            displayName = [string](Get-Value $_ "displayName" "")
            enabled = Get-Bool $_ "enabled" $true
            autoStart = Get-Bool $_ "autoStart" $false
            remoteRestart = Get-Bool $_ "remoteRestart" $false
        }
    })
}

function Get-ModuleByName {
    param([string]$Name)
    return @(Get-Modules | Where-Object { [string](Get-Value $_ "name" "") -eq $Name } | Select-Object -First 1)
}

function Invoke-GuardianStatus {
    if (-not (Test-Path -LiteralPath $GuardianScript)) { throw "Guardian script not found: $GuardianScript" }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $GuardianScript -ConfigPath $ConfigPath -LogDir $LogDir -Once -NoStart | Out-Null
    if (Test-Path -LiteralPath $StatusPath) {
        return (Get-Content -LiteralPath $StatusPath -Encoding UTF8 -Raw | ConvertFrom-Json)
    }
    throw "Status file not created: $StatusPath"
}

function Start-Module {
    param([object]$Module)
    $start = Get-Value $Module "start" $null
    if ($null -eq $start) { return [ordered]@{ ok = $false; error = "No start block." } }
    if ($DryRun) { return [ordered]@{ ok = $true; dryRun = $true; start = $start } }

    $kind = [string](Get-Value $start "kind" "")
    if ($kind -eq "process") {
        $filePath = [string](Get-Value $start "filePath" "")
        $arguments = @((Get-Value $start "arguments" @()) | ForEach-Object { [string]$_ })
        $workingDirectory = [string](Get-Value $start "workingDirectory" "")
        $params = @{ FilePath = $filePath; WindowStyle = "Hidden" }
        if ($arguments.Count -gt 0) { $params.ArgumentList = $arguments }
        if ($workingDirectory) { $params.WorkingDirectory = $workingDirectory }
        Start-Process @params
        return [ordered]@{ ok = $true; kind = $kind; filePath = $filePath }
    }
    if ($kind -eq "powershell") {
        $scriptPath = [string](Get-Value $start "scriptPath" "")
        $arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $scriptPath)
        $extra = @((Get-Value $start "arguments" @()) | ForEach-Object { [string]$_ })
        Start-Process -FilePath "powershell.exe" -ArgumentList ($arguments + $extra) -WindowStyle Hidden
        return [ordered]@{ ok = $true; kind = $kind; scriptPath = $scriptPath }
    }
    return [ordered]@{ ok = $false; error = "Unknown start kind."; kind = $kind }
}

function Restart-Component {
    if ([string]::IsNullOrWhiteSpace($ComponentName)) { throw "ComponentName is required." }
    $module = Get-ModuleByName $ComponentName
    if ($null -eq $module -or @($module).Count -eq 0) { throw "Unknown component: $ComponentName" }
    if (-not (Get-Bool $module "remoteRestart" $false)) {
        return [ordered]@{ ok = $false; command = "restart-component-json"; componentName = $ComponentName; error = "Remote restart is not enabled for this component."; status = (Invoke-GuardianStatus) }
    }
    $start = Start-Module $module
    return [ordered]@{ ok = [bool]$start.ok; command = "restart-component-json"; componentName = $ComponentName; start = $start; status = (Invoke-GuardianStatus) }
}

Ensure-LogDir

try {
    if ($Command -eq "status-json") {
        $result = [ordered]@{ ok = $true; ts = Get-NowIso; configPath = $ConfigPath; modules = (Get-ModuleSummaries); status = (Invoke-GuardianStatus) }
    } elseif ($Command -eq "modules-json") {
        $result = [ordered]@{ ok = $true; ts = Get-NowIso; configPath = $ConfigPath; modules = (Get-ModuleSummaries) }
    } elseif ($Command -eq "restart-component-json") {
        $result = Restart-Component
    }
} catch {
    $result = [ordered]@{ ok = $false; ts = Get-NowIso; command = $Command; error = $_.Exception.Message }
}

Write-ApiLog -Event $Command -Data $result
Out-Json $result
