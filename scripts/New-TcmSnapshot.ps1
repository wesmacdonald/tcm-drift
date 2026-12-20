[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$ResourceType,
    [Parameter(Mandatory)][string]$OutputPath,
    [string]$DisplayName = 'Tenant configuration baseline',
    [ValidateRange(1, 1440)][int]$TimeoutMinutes = 30,
    [ValidateRange(1, 300)][int]$PollSeconds = 15
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Graph.ps1"
if (Test-Path -LiteralPath $OutputPath) {
    throw "Output already exists: $OutputPath. Choose a new path to avoid overwriting a baseline."
}

$job = Invoke-TcmGraph -Method POST -Uri "$TcmRoot/configurationSnapshots/createSnapshot" -Body @{
    displayName = $DisplayName
    description = 'Snapshot for a reviewed configuration baseline'
    resources = @($ResourceType)
}
if (-not $job.id) { throw 'Graph did not return a snapshot job ID.' }
Write-Output "Snapshot job created: $($job.id)"
$deadline = [DateTimeOffset]::UtcNow.AddMinutes($TimeoutMinutes)
do {
    $job = Invoke-TcmGraph -Uri "$TcmRoot/configurationSnapshotJobs/$($job.id)?`$select=id,status,resourceLocation,errorDetails"
    if ($job.status -eq 'succeeded') { break }
    if ($job.status -notin @('notStarted', 'running')) {
        throw "Snapshot did not succeed (status: $($job.status)): $($job.errorDetails | ConvertTo-Json -Depth 20 -Compress)"
    }
    if ([DateTimeOffset]::UtcNow -ge $deadline) {
        throw "Snapshot job $($job.id) did not finish within $TimeoutMinutes minutes."
    }
    Start-Sleep -Seconds $PollSeconds
} while ($true)
if (-not $job.resourceLocation) { throw 'Completed snapshot has no resource location.' }

$snapshot = Invoke-TcmGraph -Uri $job.resourceLocation
if (-not $snapshot.resources -or @($snapshot.resources).Count -eq 0) {
    throw 'The snapshot contains no resources; no baseline was written.'
}
$snapshot | ConvertTo-Json -Depth 100 | Out-File -LiteralPath $OutputPath -Encoding utf8NoBOM -NoClobber
Write-Output "Snapshot saved to $OutputPath. Review it before creating a monitor."
