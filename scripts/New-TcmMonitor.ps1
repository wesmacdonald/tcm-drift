[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BaselinePath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DisplayName
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Graph.ps1"
$snapshot = Get-Content -LiteralPath $BaselinePath -Raw | ConvertFrom-Json
if (-not $snapshot.resources -or @($snapshot.resources).Count -eq 0) {
    throw 'The baseline must contain at least one resource.'
}
$baseline = @{
    displayName = $snapshot.displayName
    description = $snapshot.description
    resources = @($snapshot.resources)
}
if ($null -ne $snapshot.parameters) { $baseline.parameters = @($snapshot.parameters) }
$monitor = Invoke-TcmGraph -Method POST -Uri "$TcmRoot/configurationMonitors" -Body @{
    displayName = $DisplayName
    description = 'Monitor for a reviewed tenant configuration baseline'
    mode = 'monitorOnly'
    status = 'active'
    baseline = $baseline
}
if (-not $monitor.id) { throw 'Graph did not return a monitor ID; check Graph before retrying.' }
Write-Output "Monitor created. Save this ID for the pipeline: $($monitor.id)"
