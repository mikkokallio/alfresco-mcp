param([string]$Config = (Join-Path $PSScriptRoot 'config.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $Config -Raw | ConvertFrom-Json
foreach ($key in @('TenantId','SubscriptionId','ApiApplicationId')) {
    $id = [Guid]::Empty
    if (-not [Guid]::TryParse($c.$key, [ref]$id) -or $id -eq [Guid]::Empty) { throw "Set $key." }
}
if (-not @($c.AllowedClientIds).Count) { throw 'Set AllowedClientIds.' }
foreach ($client in $c.AllowedClientIds) {
    $id = [Guid]::Empty
    if (-not [Guid]::TryParse($client, [ref]$id) -or $id -eq [Guid]::Empty) { throw 'Invalid AllowedClientIds.' }
}
foreach ($key in @('ResourceGroup','ApimServiceName','Location')) {
    if ($c.$key -notmatch '\A[A-Za-z0-9._()-]+\z') { throw "Invalid $key." }
}
foreach ($key in @('PrincipalClaim','ScopeName')) {
    if ($c.$key -notmatch '\A[A-Za-z][A-Za-z0-9_.-]*\z') { throw "Invalid $key." }
}
if ($c.ApiPrefix -notmatch '\A[a-z][a-z0-9-]{2,39}\z') { throw 'Invalid ApiPrefix.' }
if ($c.SubnetId -notmatch '\A/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/<>]+/providers/Microsoft.Network/virtualNetworks/[^/<>]+/subnets/[^/<>]+\z') { throw 'Set SubnetId.' }
$url = $null
if (-not [Uri]::TryCreate($c.AlfrescoBaseUrl, [UriKind]::Absolute, [ref]$url) -or $url.Scheme -ne 'https' -or $url.UserInfo -or $url.Query -or $url.Fragment -or $url.AbsolutePath -notmatch '\A/[A-Za-z0-9/_-]*\z') { throw 'AlfrescoBaseUrl must be an HTTPS base URL.' }
if ($c.PublisherEmail -notmatch '\A[^@\s]+@[^@\s]+\.[^@\s]+\z' -or [string]::IsNullOrWhiteSpace($c.PublisherName)) { throw 'Set publisher contact details.' }
$account = az account show -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $account.id -ne $c.SubscriptionId -or $account.tenantId -ne $c.TenantId) { throw 'Select the configured subscription and tenant.' }
if ((az group exists --name $c.ResourceGroup -o tsv) -ne 'true') { throw 'Create ResourceGroup before deployment.' }
$token = az account get-access-token --resource https://management.azure.com --query accessToken -o tsv
if ($LASTEXITCODE -ne 0) { throw 'ARM authentication failed.' }
$headers = @{ Authorization = "Bearer $token"; 'If-Match' = '*' }
$base = "https://management.azure.com/subscriptions/$($c.SubscriptionId)/resourceGroups/$($c.ResourceGroup)/providers/Microsoft.ApiManagement/service/$($c.ApimServiceName)"
$version = '2025-09-01-preview'
function Read-Resource([string]$Uri) {
    try { Invoke-RestMethod -Uri $Uri -Headers $headers -TimeoutSec 120 }
    catch { if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }; throw }
}
function Write-Api([string]$Path, [object]$Properties, [string]$Method = 'Put') {
    $response = Invoke-WebRequest -Method $Method -Uri "$base/$($Path)?api-version=$version" -Headers $headers `
        -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes((@{properties=$Properties}|ConvertTo-Json -Depth 40))) -TimeoutSec 180
    $poll = @($response.Headers['Azure-AsyncOperation'])[0]
    if (-not $poll) { $poll = @($response.Headers['Location'])[0] }
    if ($poll -or $response.StatusCode -eq 202) {
        if (-not $poll -or -not $poll.StartsWith('https://management.azure.com/')) { throw 'No supported ARM completion URL.' }
        for ($i=0; $i -lt 120; $i++) {
            Start-Sleep -Seconds 3
            $result = Invoke-RestMethod -Uri $poll -Headers $headers -TimeoutSec 120
            $state = if ($result.status) { $result.status } else { $result.properties.provisioningState }
            if ($result.error -or $state -in @('Failed','Canceled')) { throw 'APIM operation failed.' }
            if (-not $state -or $state -eq 'Succeeded') { return }
        }
        throw 'APIM operation completion timed out.'
    }
}
function Policy([string]$Name) {
    $clients = ($c.AllowedClientIds | ForEach-Object { "<value>$_</value>" }) -join ''
    (Get-Content (Join-Path $PSScriptRoot "$Name.xml") -Raw).
        Replace('__TENANT_ID__',$c.TenantId).Replace('__API_APP_ID__',$c.ApiApplicationId).
        Replace('__SCOPE__',$c.ScopeName).Replace('__CLIENT_VALUES__',$clients).
        Replace('__PRINCIPAL_CLAIM__',$c.PrincipalClaim).Replace('__ALFRESCO_URL__',$c.AlfrescoBaseUrl.TrimEnd('/'))
}
$existing = Read-Resource "$($base)?api-version=2024-05-01"
if ($existing -and ($existing.sku.name -ne 'Developer' -or $existing.properties.virtualNetworkType -ne 'External' -or $existing.properties.virtualNetworkConfiguration.subnetResourceId -ne $c.SubnetId)) { throw 'Existing APIM has a different SKU or network configuration; choose a new name.' }
$deployment = az deployment group create --resource-group $c.ResourceGroup --name alfresco-apim `
    --template-file (Join-Path $PSScriptRoot 'main.bicep') --parameters "location=$($c.Location)" "name=$($c.ApimServiceName)" `
    "publisherEmail=$($c.PublisherEmail)" "publisherName=$($c.PublisherName)" "subnetId=$($c.SubnetId)" -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'APIM infrastructure deployment failed.' }
$gateway = $deployment.properties.outputs.gatewayUrl.value
$restId = "$($c.ApiPrefix)-rest"
$mcpId = "$($c.ApiPrefix)-mcp"
$description = 'Alfresco delegated MCP.'
foreach ($id in @($restId,$mcpId)) {
    $api = Read-Resource "$base/apis/$($id)?api-version=$version"
    if ($api -and $api.properties.description -ne $description) { throw "Unrelated API already exists: $id." }
}
$paths = @{
    '/identity' = @{get=@{operationId='identity';responses=@{'200'=@{description='Mapped repository identity'}}}}
    '/search' = @{get=@{operationId='search';parameters=@(@{name='query';'in'='query';required=$true;schema=@{type='string';minLength=1;maxLength=80}});responses=@{'200'=@{description='Authorized documents'}}}}
    '/fetch/{id}' = @{get=@{operationId='fetch';parameters=@(@{name='id';'in'='path';required=$true;schema=@{type='string';format='uuid'}});responses=@{'200'=@{description='Authorized plain text'}}}}
}
$spec = @{openapi='3.0.3';info=@{title='Alfresco';description=$description;version='1.0.0'};paths=$paths}|ConvertTo-Json -Depth 30
Write-Api "apis/$restId" @{displayName='Alfresco REST';description=$description;path=$restId;protocols=@('https');type='http';serviceUrl=$c.AlfrescoBaseUrl.TrimEnd('/');subscriptionRequired=$true;format='openapi+json';value=$spec}
Write-Api "apis/$restId/policies/policy" @{format='rawxml';value=(Policy 'auth')}
foreach ($op in @('identity','search','fetch')) { Write-Api "apis/$restId/operations/$op/policies/policy" @{format='rawxml';value=(Policy $op)} }
$existingMcp = Read-Resource "$base/apis/$($mcpId)?api-version=$version"
if ($existingMcp) { Write-Api "apis/$mcpId" @{subscriptionRequired=$true} 'Patch' }
else { Write-Api "apis/$mcpId" @{displayName='Alfresco MCP';description=$description;path=$mcpId;protocols=@('https');type='mcp';subscriptionRequired=$true} }
Write-Api "apis/$mcpId/policies/policy" @{format='rawxml';value=(Policy 'auth')}
foreach ($op in @('identity','search','fetch')) {
    Write-Api "apis/$mcpId/tools/$($c.ApiPrefix)-$op" @{displayName=$op;description=$op;operationId="$($base.Replace('https://management.azure.com',''))/apis/$restId/operations/$op"}
}
foreach ($id in @($restId,$mcpId)) { Write-Api "apis/$id" @{subscriptionRequired=$false} 'Patch' }
Write-Output "MCP endpoint: $($gateway.TrimEnd('/'))/$mcpId/mcp"
