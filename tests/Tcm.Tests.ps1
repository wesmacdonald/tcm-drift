BeforeAll {
    $script:root = Split-Path $PSScriptRoot -Parent
    $script:monitorId = 'c91a1470-acc9-4585-bc03-522ae898f82f'
}

Describe 'TCM scripts' {
    BeforeEach {
        $global:LASTEXITCODE = 0
        Mock az { 'test-token' }
    }

    It 'creates a snapshot after a successful asynchronous job' {
        Mock Invoke-RestMethod {
            $Headers.Authorization | Should -Be ('Bearer ' + 'test-token')
            $MaximumRedirection | Should -Be 0
            if ($Method -eq 'POST') {
                $request = $Body | ConvertFrom-Json
                $request.resources[0] | Should -Be 'microsoft.entra.conditionalAccessPolicy'
                return @{ id = 'snapshot-job' }
            }
            if ($Uri -like '*configurationSnapshotJobs*') {
                return @{ id = 'snapshot-job'; status = 'succeeded'; resourceLocation = 'https://graph.microsoft.com/v1.0/admin/configurationManagement/configurationSnapshots/one' }
            }
            return @{ displayName = 'baseline'; resources = @(@{ resourceType = 'example'; properties = @{ Name = 'test' } }) }
        }
        $path = Join-Path $TestDrive 'baseline.json'
        & "$script:root/scripts/New-TcmSnapshot.ps1" -ResourceType 'microsoft.entra.conditionalAccessPolicy' -OutputPath $path
        (Get-Content -Raw $path | ConvertFrom-Json).resources[0].resourceType | Should -Be 'example'
        { & "$script:root/scripts/New-TcmSnapshot.ps1" -ResourceType 'example' -OutputPath $path } | Should -Throw '*already exists*'
    }

    It 'rejects a partial snapshot' {
        Mock Invoke-RestMethod {
            if ($Method -eq 'POST') { return @{ id = 'snapshot-job' } }
            return @{ id = 'snapshot-job'; status = 'partiallySuccessful'; errorDetails = @('incomplete') }
        }
        $path = Join-Path $TestDrive 'partial.json'
        { & "$script:root/scripts/New-TcmSnapshot.ps1" -ResourceType 'example' -OutputPath $path } | Should -Throw '*partiallySuccessful*'
        Test-Path $path | Should -BeFalse
    }

    It 'creates a monitor-only monitor using the reviewed baseline' {
        $path = Join-Path $TestDrive 'reviewed.json'
        '{"id":"old-id","displayName":"reviewed","resources":[{"resourceType":"example","properties":{"Name":"test"}}]}' | Set-Content $path
        Mock Invoke-RestMethod {
            $request = $Body | ConvertFrom-Json
            $request.mode | Should -Be 'monitorOnly'
            $request.status | Should -Be 'active'
            $request.baseline.id | Should -BeNullOrEmpty
            $request.baseline.resources[0].properties.Name | Should -Be 'test'
            return @{ id = 'new-monitor' }
        }
        { & "$script:root/scripts/New-TcmMonitor.ps1" -BaselinePath $path -DisplayName 'test' } | Should -Not -Throw
    }

    It 'checks all pages and fails on active drift' {
        Mock Invoke-RestMethod {
            if ($Uri -like '*configurationMonitors/*') { return @{ status = 'active'; mode = 'monitorOnly' } }
            if ($Uri -like '*configurationMonitoringResults*') {
                return @{ value = @(@{ runStatus = 'successful'; runInitiationDateTime = [DateTimeOffset]::UtcNow.ToString('o'); runCompletionDateTime = [DateTimeOffset]::UtcNow.ToString('o') }) }
            }
            if ($Uri -like '*page=2*') { return @{ value = @(@{ status = 'active'; resourceType = 'example' }) } }
            return @{ value = @(@{ status = 'fixed' }); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/admin/configurationManagement/configurationDrifts?page=2' }
        }
        $path = Join-Path $TestDrive 'drift.json'
        { & "$script:root/scripts/Test-TcmDrift.ps1" -MonitorId $script:monitorId -ReportPath $path } | Should -Throw '*1 active configuration drift*'
        @( (Get-Content -Raw $path | ConvertFrom-Json).activeDrifts ).Count | Should -Be 1
    }

    It 'fails when the latest result is unsuccessful even if there are no drifts' {
        Mock Invoke-RestMethod {
            if ($Uri -like '*configurationMonitors/*') { return @{ status = 'active'; mode = 'monitorOnly' } }
            return @{ value = @(@{ runStatus = 'failed'; runInitiationDateTime = [DateTimeOffset]::UtcNow.ToString('o') }) }
        }
        { & "$script:root/scripts/Test-TcmDrift.ps1" -MonitorId $script:monitorId -ReportPath (Join-Path $TestDrive 'failed.json') } | Should -Throw '*not successful*'
    }

    It 'reports healthy when the latest run is recent and no active drift exists' {
        Mock Invoke-RestMethod {
            if ($Uri -like '*configurationMonitors/*') { return @{ status = 'active'; mode = 'monitorOnly' } }
            if ($Uri -like '*configurationMonitoringResults*') {
                return @{ value = @(@{ runStatus = 'successful'; runInitiationDateTime = [DateTimeOffset]::UtcNow.ToString('o'); runCompletionDateTime = [DateTimeOffset]::UtcNow.ToString('o') }) }
            }
            return @{ value = @() }
        }
        $path = Join-Path $TestDrive 'healthy.json'
        & "$script:root/scripts/Test-TcmDrift.ps1" -MonitorId $script:monitorId -ReportPath $path
        @( (Get-Content -Raw $path | ConvertFrom-Json).activeDrifts ).Count | Should -Be 0
    }

    It 'fails when the latest successful run is stale' {
        Mock Invoke-RestMethod {
            if ($Uri -like '*configurationMonitors/*') { return @{ status = 'active'; mode = 'monitorOnly' } }
            return @{ value = @(@{ runStatus = 'successful'; runInitiationDateTime = [DateTimeOffset]::UtcNow.AddDays(-2).ToString('o'); runCompletionDateTime = [DateTimeOffset]::UtcNow.AddDays(-2).ToString('o') }) }
        }
        { & "$script:root/scripts/Test-TcmDrift.ps1" -MonitorId $script:monitorId -ReportPath (Join-Path $TestDrive 'stale.json') } | Should -Throw '*older than*'
    }

    It 'rejects unknown drift states instead of reporting healthy' {
        Mock Invoke-RestMethod {
            if ($Uri -like '*configurationMonitors/*') { return @{ status = 'active'; mode = 'monitorOnly' } }
            if ($Uri -like '*configurationMonitoringResults*') {
                return @{ value = @(@{ runStatus = 'successful'; runInitiationDateTime = [DateTimeOffset]::UtcNow.ToString('o'); runCompletionDateTime = [DateTimeOffset]::UtcNow.ToString('o') }) }
            }
            return @{ value = @(@{ status = 'unknownFutureValue' }) }
        }
        { & "$script:root/scripts/Test-TcmDrift.ps1" -MonitorId $script:monitorId -ReportPath (Join-Path $TestDrive 'unknown.json') } | Should -Throw '*unknown status*'
    }

    It 'rejects off-host Graph links before obtaining a token' {
        . "$script:root/scripts/Graph.ps1"
        { Invoke-TcmGraph -Uri 'https://example.com/v1.0/steal' } | Should -Throw '*unexpected URL*'
        Should -Invoke az -Times 0
    }
}
