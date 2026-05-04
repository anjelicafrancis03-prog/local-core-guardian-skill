param(
    [string]$Name = "LocalCoreGuardian",
    [string]$SupervisorName = "LocalCoreGuardianSupervisor"
)

$ErrorActionPreference = "Stop"

$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
foreach ($entryName in @($Name, $SupervisorName)) {
    $item = Get-ItemProperty -Path $runKey -Name $entryName -ErrorAction SilentlyContinue
    if ($item) {
        Remove-ItemProperty -Path $runKey -Name $entryName
        Write-Output "Removed HKCU Run entry: $entryName"
    } else {
        Write-Output "HKCU Run entry not found: $entryName"
    }
}
