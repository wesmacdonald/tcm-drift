[CmdletBinding()]
param(
    [Parameter(Mandatory)][guid]$MonitorId,
    [ValidateRange(1, 168)][int]$MaxAgeHours = 24,
    [Parameter(Mandatory)][string]$ReportPath
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Graph.ps1"
$id = $MonitorId.ToString()
$monitor = Invoke-TcmGraph -Uri "$TcmRoot/configurationMonitors/$id`?`$select=id,displayName,status,mode"
if ($monitor.status -ne 'active' -or $monitor.mode -ne 'monitorOnly') {
    throw "Monitor $id is not an active monitorOnly monitor."
}
$filter = [uri]::EscapeDataString("monitorId eq '$id'")
$results = @(Get-TcmCollection -Uri "$TcmRoot/configurationMonitoringResults?`$filter=$filter&`$select=id,monitorId,runInitiationDateTime,runCompletionDateTime,runStatus,errorDetails,driftsCount")
$latest = $results | Sort-Object { [DateTimeOffset]$_.runInitiationDateTime } -Descending | Select-Object -First 1
if (-not $latest) { throw "Monitor $id has no monitoring results yet." }
if ($latest.runStatus -ne 'successful') {
    throw "The latest monitor run was not successful (status: $($latest.runStatus)). Inspect the monitor result in Graph."
}
if (-not $latest.runCompletionDateTime -or
    [DateTimeOffset]$latest.runCompletionDateTime -lt [DateTimeOffset]::UtcNow.AddHours(-$MaxAgeHours)) {
    throw "The latest successful monitor run is older than $MaxAgeHours hours or has no completion time."
}
$drifts = @(Get-TcmCollection -Uri "$TcmRoot/configurationDrifts?`$filter=$filter&`$select=id,monitorId,status,resourceType,baselineResourceDisplayName,firstReportedDateTime,driftedProperties")
if (@($drifts | Where-Object { $_.status -notin @('active', 'fixed') }).Count -gt 0) {
    throw 'Graph returned a drift with an unknown status; the monitor cannot be reported as healthy.'
}
$active = @($drifts | Where-Object { $_.status -eq 'active' })
$report = [ordered]@{
    monitorId = $id
    checkedAt = [DateTimeOffset]::UtcNow.ToString('o')
    latestResult = $latest
    activeDrifts = $active
}
$report | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $ReportPath -Encoding utf8NoBOM
if ($active.Count -gt 0) {
    throw "Detected $($active.Count) active configuration drift(s). See the restricted report."
}
Write-Output "Monitor $id is healthy; no active configuration drift found."
