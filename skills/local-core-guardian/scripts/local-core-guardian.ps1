param(
    [string]$ConfigPath = ".\local-core-guardian.config.example.json",
    [string]$LogDir = ".\logs\local-core-guardian",
    [string]$DisableFile = ".\local-core-guardian.disable",
    [int]$IntervalSeconds = 30,
    [int]$MissingChecksBeforeStart = 2,
    [int]$MaxStartsPerHour = 4,
    [int]$CriticalFreeVirtualMb = 512,
    [int]$CriticalFreePhysicalMb = 512,
    [switch]$Once,
    [switch]$NoStart
)

$ErrorActionPreference = "Continue"

$StatusPath = Join-Path $LogDir "status.json"
$JsonLogPath = Join-Path $LogDir "guardian.jsonl"
$Mutex = $null

function Resolve-PathForUse {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $PSScriptRoot $Path)
}

$ConfigPath = Resolve-PathForUse $ConfigPath
$LogDir = Resolve-PathForUse $LogDir
$DisableFile = Resolve-PathForUse $DisableFile
$StatusPath = Join-Path $LogDir "status.json"
$JsonLogPath = Join-Path $LogDir "guardian.jsonl"

function Ensure-LogDir {
    if (-not (Test-Path -LiteralPath $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
}

function Get-NowIso {
    return (Get-Date).ToString("o")
}

function Write-GuardianLog {
    param([string]$Level, [string]$Event, [object]$Data)
    Ensure-LogDir
    $entry = [ordered]@{
        ts = Get-NowIso
        level = $Level
        event = $Event
        data = $Data
    }
    ($entry | ConvertTo-Json -Depth 12 -Compress) | Add-Content -LiteralPath $JsonLogPath -Encoding UTF8
}

function Read-Config {
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        throw "Config not found: $ConfigPath"
    }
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

function Get-StatePath {
    param([string]$Name)
    return (Join-Path $LogDir ("state-{0}.json" -f $Name))
}

function Read-State {
    param([string]$Name)
    Ensure-LogDir
    $path = Get-StatePath $Name
    if (Test-Path -LiteralPath $path) {
        try {
            $state = Get-Content -LiteralPath $path -Encoding UTF8 -Raw | ConvertFrom-Json
            if ($null -eq $state.missingStreak) { $state | Add-Member -NotePropertyName missingStreak -NotePropertyValue 0 -Force }
            if ($null -eq $state.restartHistory) { $state | Add-Member -NotePropertyName restartHistory -NotePropertyValue @() -Force }
            return $state
        } catch {
            Write-GuardianLog -Level "warn" -Event "state_reset" -Data @{ component = $Name; error = $_.Exception.Message }
        }
    }
    return [pscustomobject]@{ missingStreak = 0; restartHistory = @(); lastAction = $null; lastHealthy = $null }
}

function Save-State {
    param([string]$Name, [object]$State)
    Ensure-LogDir
    ($State | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath (Get-StatePath $Name) -Encoding UTF8
}

function Get-MemorySnapshot {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($null -eq $os) {
        return [ordered]@{ freePhysicalMb = $null; freeVirtualMb = $null; totalVirtualMb = $null }
    }
    return [ordered]@{
        freePhysicalMb = [math]::Round($os.FreePhysicalMemory / 1024, 1)
        freeVirtualMb = [math]::Round($os.FreeVirtualMemory / 1024, 1)
        totalVirtualMb = [math]::Round($os.TotalVirtualMemorySize / 1024, 1)
    }
}

function Test-ProcessCheck {
    param([object]$Check)
    $name = [string](Get-Value $Check "processName" "")
    $exe = [string](Get-Value $Check "executablePath" "")
    $pattern = [string](Get-Value $Check "commandLinePattern" "")
    $minCount = [int](Get-Value $Check "minCount" 1)

    $items = if ($name) {
        @(Get-CimInstance Win32_Process -Filter ("Name = '{0}'" -f $name.Replace("'", "''")) -ErrorAction SilentlyContinue)
    } else {
        @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    }

    if ($exe) { $items = @($items | Where-Object { $_.ExecutablePath -ieq $exe }) }
    if ($pattern) { $items = @($items | Where-Object { $_.CommandLine -match $pattern }) }

    return [ordered]@{
        kind = "process"
        ok = ($items.Count -ge $minCount)
        processCount = $items.Count
        processIds = @($items | ForEach-Object { $_.ProcessId })
        minCount = $minCount
    }
}

function Test-TcpListenerCheck {
    param([object]$Check)
    $ports = @((Get-Value $Check "ports" @()) | ForEach-Object { [int]$_ })
    $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in $ports })
    $seen = @($listeners | ForEach-Object { [int]$_.LocalPort } | Select-Object -Unique)
    $missing = @($ports | Where-Object { $_ -notin $seen })
    return [ordered]@{
        kind = "tcp-listener"
        ok = ($missing.Count -eq 0)
        ports = $ports
        missingPorts = $missing
        listeners = @($listeners | ForEach-Object { [ordered]@{ localAddress = $_.LocalAddress; localPort = [int]$_.LocalPort; owningProcess = [int]$_.OwningProcess } })
    }
}

function Test-FileExistsCheck {
    param([object]$Check)
    $paths = @((Get-Value $Check "paths" @()) | ForEach-Object { [string]$_ })
    $rows = @($paths | ForEach-Object { [ordered]@{ path = $_; exists = (Test-Path -LiteralPath $_) } })
    return [ordered]@{
        kind = "file-exists"
        ok = (@($rows | Where-Object { -not $_.exists }).Count -eq 0)
        paths = $rows
    }
}

function Test-CommandCheck {
    param([object]$Check)
    $command = [string](Get-Value $Check "command" "")
    $arguments = @((Get-Value $Check "arguments" @()) | ForEach-Object { [string]$_ })
    $workingDirectory = [string](Get-Value $Check "workingDirectory" "")
    $expectedExitCode = [int](Get-Value $Check "expectedExitCode" 0)
    $outputRegex = [string](Get-Value $Check "outputRegex" "")

    if (-not (Test-Path -LiteralPath $command)) {
        return [ordered]@{ kind = "command"; ok = $false; command = $command; error = "Command not found." }
    }

    try {
        $old = Get-Location
        if ($workingDirectory) { Set-Location -LiteralPath $workingDirectory }
        $output = (& $command @arguments 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
        $exitCode = $LASTEXITCODE
        Set-Location $old
        $outputOk = (-not $outputRegex) -or ($output -match $outputRegex)
        return [ordered]@{
            kind = "command"
            ok = ($exitCode -eq $expectedExitCode -and $outputOk)
            command = $command
            exitCode = $exitCode
            expectedExitCode = $expectedExitCode
            outputOk = [bool]$outputOk
            output = $output
        }
    } catch {
        return [ordered]@{ kind = "command"; ok = $false; command = $command; error = $_.Exception.Message }
    }
}

function Test-ShortcutCheck {
    param([object]$Check)
    $items = @((Get-Value $Check "shortcuts" @()))
    $shell = New-Object -ComObject WScript.Shell
    $rows = @($items | ForEach-Object {
        $path = [string]$_.path
        $exists = Test-Path -LiteralPath $path
        $target = $null
        $arguments = $null
        if ($exists) {
            $shortcut = $shell.CreateShortcut($path)
            $target = [string]$shortcut.TargetPath
            $arguments = [string]$shortcut.Arguments
        }
        [ordered]@{
            path = $path
            exists = [bool]$exists
            targetPath = $target
            arguments = $arguments
            ok = ([bool]$exists -and $target -ieq [string]$_.targetPath -and $arguments -eq [string]$_.arguments)
        }
    })
    return [ordered]@{
        kind = "shortcut"
        ok = (@($rows | Where-Object { -not $_.ok }).Count -eq 0)
        shortcuts = $rows
    }
}

function Invoke-Check {
    param([object]$Check)
    $kind = [string](Get-Value $Check "kind" "")
    switch ($kind) {
        "process" { return Test-ProcessCheck $Check }
        "tcp-listener" { return Test-TcpListenerCheck $Check }
        "file-exists" { return Test-FileExistsCheck $Check }
        "command" { return Test-CommandCheck $Check }
        "shortcut" { return Test-ShortcutCheck $Check }
        default { return [ordered]@{ kind = $kind; ok = $false; error = "Unknown check kind." } }
    }
}

function Test-Component {
    param([object]$Component)
    $checks = @((Get-Value $Component "checks" @()))
    $results = @($checks | ForEach-Object { Invoke-Check $_ })
    return [ordered]@{
        healthy = ($results.Count -gt 0 -and @($results | Where-Object { -not [bool]$_.ok }).Count -eq 0)
        checks = $results
    }
}

function Start-Component {
    param([object]$Component, [switch]$DryRun)
    $start = Get-Value $Component "start" $null
    if ($null -eq $start) { return [ordered]@{ ok = $false; error = "No start block." } }
    $kind = [string](Get-Value $start "kind" "")
    if ($DryRun) { return [ordered]@{ ok = $true; dryRun = $true; start = $start } }

    try {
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
    } catch {
        return [ordered]@{ ok = $false; error = $_.Exception.Message; kind = $kind }
    }
}

function Invoke-ComponentCycle {
    param([object]$Component, [object]$Memory)
    $name = [string](Get-Value $Component "name" "unnamed")
    $displayName = [string](Get-Value $Component "displayName" $name)
    $autoStart = Get-Bool $Component "autoStart" $false
    $state = Read-State $name
    $test = Test-Component $Component
    $now = Get-Date

    if ([bool]$test.healthy) {
        $state.missingStreak = 0
        $state.lastHealthy = Get-NowIso
        $state.lastAction = "healthy"
        Save-State $name $state
        return [ordered]@{ name = $name; displayName = $displayName; enabled = $true; autoStart = $autoStart; healthy = $true; action = "healthy"; detail = $test }
    }

    $state.missingStreak = [int]$state.missingStreak + 1
    $history = @($state.restartHistory | Where-Object { try { ([datetime]$_) -gt $now.AddHours(-1) } catch { $false } })
    $base = [ordered]@{ name = $name; displayName = $displayName; enabled = $true; autoStart = $autoStart; healthy = $false; missingStreak = [int]$state.missingStreak; detail = $test }
    Write-GuardianLog -Level "warn" -Event "component_unhealthy" -Data $base

    if (-not $autoStart) {
        $state.restartHistory = $history
        $state.lastAction = "check_only_unhealthy"
        Save-State $name $state
        $base.action = "check_only_unhealthy"
        return $base
    }

    if ([int]$state.missingStreak -lt $MissingChecksBeforeStart) {
        $state.restartHistory = $history
        $state.lastAction = "missing_wait"
        Save-State $name $state
        $base.action = "missing_wait"
        return $base
    }

    if ($history.Count -ge $MaxStartsPerHour) {
        $state.restartHistory = $history
        $state.lastAction = "rate_limited"
        Save-State $name $state
        $base.action = "rate_limited"
        return $base
    }

    if ($Memory.freeVirtualMb -ne $null -and $Memory.freeVirtualMb -lt $CriticalFreeVirtualMb) {
        $state.restartHistory = $history
        $state.lastAction = "defer_low_virtual_memory"
        Save-State $name $state
        $base.action = "defer_low_virtual_memory"
        return $base
    }

    if ($Memory.freePhysicalMb -ne $null -and $Memory.freePhysicalMb -lt $CriticalFreePhysicalMb) {
        $state.restartHistory = $history
        $state.lastAction = "defer_low_physical_memory"
        Save-State $name $state
        $base.action = "defer_low_physical_memory"
        return $base
    }

    $start = Start-Component -Component $Component -DryRun:$NoStart
    if ([bool]$start.ok) {
        $history += $now.ToString("o")
        $state.restartHistory = $history
        $state.missingStreak = 0
        $state.lastAction = if ($NoStart) { "would_start" } else { "started" }
        Save-State $name $state
        $base.action = $state.lastAction
        $base.start = $start
        Write-GuardianLog -Level "info" -Event "component_start_requested" -Data $base
        return $base
    }

    $state.restartHistory = $history
    $state.lastAction = "start_failed"
    Save-State $name $state
    $base.action = "start_failed"
    $base.start = $start
    Write-GuardianLog -Level "error" -Event "component_start_failed" -Data $base
    return $base
}

function Invoke-GuardianCycle {
    Ensure-LogDir
    $config = Read-Config
    $memory = Get-MemorySnapshot
    $status = [ordered]@{
        ts = Get-NowIso
        configPath = $ConfigPath
        disabled = (Test-Path -LiteralPath $DisableFile)
        noStart = [bool]$NoStart
        once = [bool]$Once
        memory = $memory
        components = @()
    }

    if ($status.disabled) {
        $status.action = "disabled"
        ($status | ConvertTo-Json -Depth 14) | Set-Content -LiteralPath $StatusPath -Encoding UTF8
        return
    }

    foreach ($component in @($config.components)) {
        if (-not (Get-Bool $component "enabled" $true)) {
            $status.components += [ordered]@{ name = [string](Get-Value $component "name" "unnamed"); enabled = $false; healthy = $null; action = "disabled_module" }
            continue
        }
        $status.components += Invoke-ComponentCycle -Component $component -Memory $memory
    }
    ($status | ConvertTo-Json -Depth 14) | Set-Content -LiteralPath $StatusPath -Encoding UTF8
    if ($Once) { Write-GuardianLog -Level "info" -Event "guardian_once" -Data $status }
}

Ensure-LogDir
$created = $false
$Mutex = New-Object System.Threading.Mutex($true, "Local\LocalCoreGuardian", [ref]$created)
if (-not $created) {
    Write-GuardianLog -Level "info" -Event "already_running" -Data @{ pid = $PID }
    exit 0
}

Write-GuardianLog -Level "info" -Event "guardian_started" -Data @{
    configPath = $ConfigPath
    intervalSeconds = $IntervalSeconds
    once = [bool]$Once
    noStart = [bool]$NoStart
}

while ($true) {
    Invoke-GuardianCycle
    if ($Once) { break }
    Start-Sleep -Seconds $IntervalSeconds
}
