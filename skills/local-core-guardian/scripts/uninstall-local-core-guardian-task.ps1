param(
    [string]$TaskName = "LocalCoreGuardian",
    [string]$TaskPath = "\LocalCoreGuardian\"
)

$ErrorActionPreference = "Stop"

$task = Get-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -ErrorAction SilentlyContinue
if ($task) {
    Unregister-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -Confirm:$false
    Write-Output "Uninstalled scheduled task: $TaskPath$TaskName"
} else {
    Write-Output "Scheduled task not found: $TaskPath$TaskName"
}
