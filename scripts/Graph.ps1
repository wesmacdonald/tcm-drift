$GraphRoot = 'https://graph.microsoft.com/v1.0'
$TcmRoot = "$GraphRoot/admin/configurationManagement"

function Invoke-TcmGraph {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        $Body
    )

    $target = [uri]$Uri
    if (-not $target.IsAbsoluteUri -or $target.Scheme -ne 'https' -or
        $target.Host -ne 'graph.microsoft.com' -or $target.Port -ne 443 -or
        $target.UserInfo -or -not $target.AbsolutePath.StartsWith('/v1.0/')) {
        throw 'Refusing to send a Graph token to an unexpected URL.'
    }

    $token = az account get-access-token --resource-type ms-graph --query accessToken --output tsv
    if ($LASTEXITCODE -ne 0 -or -not $token) {
        throw 'Could not obtain a Microsoft Graph token from Azure CLI.'
    }
    $request = @{
        Uri = $Uri
        Method = $Method
        Headers = @{ Authorization = ('Bearer' + ' ' + $token); Prefer = 'include-unknown-enum-members' }
        MaximumRedirection = 0
        ErrorAction = 'Stop'
    }
    if ($PSBoundParameters.ContainsKey('Body')) {
        $request.ContentType = 'application/json'
        $request.Body = ConvertTo-Json -InputObject $Body -Depth 100 -Compress
    }
    Invoke-RestMethod @request
}

function Get-TcmCollection {
    param([Parameter(Mandatory)][string]$Uri)
    do {
        $page = Invoke-TcmGraph -Uri $Uri
        if ($null -eq $page.value) {
            throw 'Graph returned a collection without a value property.'
        }
        $page.value
        $Uri = $page.'@odata.nextLink'
    } while ($Uri)
}
