param(
    [string]$MonitorId = '',
    [bool]$FailOnDrift = $true,
    [string]$OutDir = '.'
)
$ErrorActionPreference = 'Stop'

# Token for the app behind the service connection (no secrets stored)
$token   = az account get-access-token --resource https://graph.microsoft.com --query accessToken -o tsv
$headers = @{ Authorization = "Bearer $token" }
$base    = 'https://graph.microsoft.com/beta/admin/configurationManagement'

function Get-GraphAll([string]$Uri) {
    $items = @()
    while ($Uri) {
        $r = Invoke-RestMethod -Uri $Uri -Headers $headers -Method Get
        $items += $r.value
        $Uri = $r.'@odata.nextLink'
    }
    $items
}

# 1. Monitors in scope
$monitors = Get-GraphAll "$base/configurationMonitors"
if ($MonitorId) { $monitors = $monitors | Where-Object id -eq $MonitorId }
$monitorNames = @{}; $monitors | ForEach-Object { $monitorNames[$_.id] = $_.displayName }

foreach ($m in $monitors | Where-Object status -ne 'active') {
    Write-Host "##vso[task.logissue type=warning]Monitor '$($m.displayName)' is $($m.status)."
}

# 2. Latest run per monitor – flag failed runs
$results = Get-GraphAll "$base/configurationMonitoringResults"
foreach ($m in $monitors) {
    $last = $results | Where-Object monitorId -eq $m.id |
            Sort-Object runInitiationDateTime -Descending | Select-Object -First 1
    if ($last -and $last.runStatus -ne 'successful') {
        Write-Host "##vso[task.logissue type=warning]Last run of '$($m.displayName)' was '$($last.runStatus)'."
    }
}

# 3. Active drifts (driftedProperties is only returned with $select)
$filter = "status eq 'active'"
if ($MonitorId) { $filter += " and monitorId eq '$MonitorId'" }
$select = 'id,monitorId,resourceType,baselineResourceDisplayName,firstReportedDateTime,status,driftedProperties,resourceInstanceIdentifier'
$drifts = Get-GraphAll ("$base/configurationDrifts?`$filter=" + [uri]::EscapeDataString($filter) + "&`$select=$select")

# 4. Report: JSON artifact + Markdown on the run summary tab
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$drifts | ConvertTo-Json -Depth 20 | Set-Content "$OutDir/active-drifts.json"

$md = @("# Tenant configuration drift – $(Get-Date -Format u)", '',
        "Monitors checked: $($monitors.Count) | Active drifts: $($drifts.Count)", '')
if ($drifts) {
    $md += '| Monitor | Resource type | Resource | First reported (UTC) | Drifted properties |'
    $md += '|---|---|---|---|---|'
    foreach ($d in $drifts) {
        $props = ($d.driftedProperties | ForEach-Object {
            "$($_.propertyName): expected ``$($_.desiredValue | ConvertTo-Json -Compress)`` found ``$($_.currentValue | ConvertTo-Json -Compress)``"
        }) -join '<br>'
        $md += "| $($monitorNames[$d.monitorId]) | $($d.resourceType) | $($d.baselineResourceDisplayName) | $($d.firstReportedDateTime) | $props |"
        Write-Host "##vso[task.logissue type=warning]Drift: $($d.resourceType) '$($d.baselineResourceDisplayName)'"
    }
}
$md | Set-Content "$OutDir/drift-summary.md"
Write-Host "##vso[task.uploadsummary]$OutDir/drift-summary.md"

if ($drifts.Count -gt 0 -and $FailOnDrift) {
    Write-Host "##vso[task.logissue type=error]$($drifts.Count) active drift(s) detected."
    exit 1
}
Write-Host "No active drift detected."
