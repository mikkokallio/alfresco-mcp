param([string]$Config = (Join-Path $PSScriptRoot 'config.json'))
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $Config -Raw | ConvertFrom-Json
foreach ($key in @('TenantId','SubscriptionId','BackendApplicationId')) {
    $id = [Guid]::Empty
    if (-not [Guid]::TryParse($c.$key, [ref]$id) -or $id -eq [Guid]::Empty) { throw "Set $key." }
}
if (-not @($c.AllowedClientIds).Count) { throw 'Set AllowedClientIds.' }
foreach ($client in $c.AllowedClientIds) {
    $id = [Guid]::Empty
    if (-not [Guid]::TryParse($client, [ref]$id) -or $id -eq [Guid]::Empty) { throw 'Invalid AllowedClientIds.' }
}
foreach ($key in @('ResourceGroup','Location','FunctionAppName','NetworkResourceGroup','VnetName','IntegrationSubnetName','StorageSubnetName')) {
    if ($c.$key -notmatch '\A[A-Za-z0-9._()-]+\z') { throw "Invalid $key." }
}
if ($c.FunctionAppName -notmatch '\A[a-z][a-z0-9-]{2,39}\z') { throw 'FunctionAppName must be 3-40 lowercase letters, digits or hyphens.' }
if ($c.IntegrationSubnetName -eq $c.StorageSubnetName) { throw 'Use separate integration and private-endpoint subnets.' }
foreach ($key in @('PrincipalClaim','ScopeName')) {
    if ($c.$key -notmatch '\A[A-Za-z][A-Za-z0-9_.-]*\z') { throw "Invalid $key." }
}
$url = $null
if (-not [Uri]::TryCreate($c.AlfrescoBaseUrl, [UriKind]::Absolute, [ref]$url) -or $url.Scheme -ne 'https' -or $url.UserInfo -or $url.Query -or $url.Fragment -or $url.AbsolutePath -notmatch '\A/[A-Za-z0-9/_-]*\z') { throw 'AlfrescoBaseUrl must be an HTTPS base URL.' }
$account = az account show -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $account.id -ne $c.SubscriptionId -or $account.tenantId -ne $c.TenantId) { throw 'Select the configured subscription and tenant.' }
if ((az group exists --name $c.ResourceGroup -o tsv) -ne 'true') { throw 'Create ResourceGroup before deployment.' }
$subnet = az network vnet subnet show -g $c.NetworkResourceGroup --vnet-name $c.VnetName -n $c.IntegrationSubnetName -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or 'Microsoft.App/environments' -notin @($subnet.delegations.serviceName)) { throw 'Integration subnet requires Microsoft.App/environments delegation.' }
az network vnet subnet show -g $c.NetworkResourceGroup --vnet-name $c.VnetName -n $c.StorageSubnetName -o none
if ($LASTEXITCODE -ne 0) { throw 'Storage subnet not found.' }
$graphToken = az account get-access-token --resource-type ms-graph --query accessToken -o tsv
if ($LASTEXITCODE -ne 0) { throw 'Graph authentication failed.' }
function Graph([string]$Method, [string]$Path, [object]$Body = $null) {
    $args = @{Method=$Method;Uri="https://graph.microsoft.com/v1.0/$Path";Headers=@{Authorization="Bearer $graphToken"};TimeoutSec=120}
    if ($null -ne $Body) { $args.ContentType='application/json';$args.Body=[Text.Encoding]::UTF8.GetBytes(($Body|ConvertTo-Json -Depth 30)) }
    Invoke-RestMethod @args
}
$backend = Graph Get "applications?`$filter=appId eq '$($c.BackendApplicationId)'"
if ($backend.value.Count -ne 1 -or $backend.value[0].api.requestedAccessTokenVersion -ne 2 -or "api://$($c.BackendApplicationId)" -notin $backend.value[0].identifierUris) { throw 'Backend API requires v2 tokens and api://<application-id> identifier URI.' }
$scope = @($backend.value[0].api.oauth2PermissionScopes | Where-Object { $_.value -eq $c.ScopeName -and $_.isEnabled })
if ($scope.Count -ne 1) { throw 'Enabled backend delegated scope not found.' }
$name = "alfresco-mcp-$($c.FunctionAppName)"
if ($c.McpApplicationObjectId) {
    $registration = Graph Get "applications/$($c.McpApplicationObjectId)"
    if ($registration.displayName -ne $name -or $registration.appId -ne $c.McpApplicationId) { throw 'MCP registration does not match this configuration.' }
} else {
    $existing = Graph Get "applications?`$filter=displayName eq '$name'"
    if ($existing.value.Count) { throw 'An MCP registration with this name exists; restore its application IDs in config.json.' }
    $registration = Graph Post applications @{displayName=$name;signInAudience='AzureADMyOrg';api=@{requestedAccessTokenVersion=2}}
    $c | Add-Member -NotePropertyName McpApplicationObjectId -NotePropertyValue $registration.id -Force
    $c | Add-Member -NotePropertyName McpApplicationId -NotePropertyValue $registration.appId -Force
    $c | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Config
}
$scopeId = @($registration.api.oauth2PermissionScopes | Where-Object { $_.value -eq 'mcp_access' }).id
if (-not $scopeId) { $scopeId = [Guid]::NewGuid().ToString() }
Graph Patch "applications/$($registration.id)" @{
    identifierUris=@("api://$($registration.appId)")
    requiredResourceAccess=@(@{resourceAppId=$c.BackendApplicationId;resourceAccess=@(@{id=$scope[0].id;type='Scope'})})
    api=@{
        requestedAccessTokenVersion=2
        oauth2PermissionScopes=@(@{id=$scopeId;value='mcp_access';type='User';isEnabled=$true;adminConsentDisplayName='Read Alfresco';adminConsentDescription='Read Alfresco as the signed-in user.';userConsentDisplayName='Read Alfresco';userConsentDescription='Read Alfresco as you.'})
    }
} | Out-Null
Graph Patch "applications/$($registration.id)" @{api=@{
    preAuthorizedApplications=@($c.AllowedClientIds | ForEach-Object { @{appId=$_;delegatedPermissionIds=@($scopeId)} })
}} | Out-Null
$principals = Graph Get "servicePrincipals?`$filter=appId eq '$($registration.appId)'"
if (-not $principals.value.Count) { Graph Post servicePrincipals @{appId=$registration.appId} | Out-Null }
$temporary = Join-Path ([IO.Path]::GetTempPath()) "alfresco-flex-$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $temporary | Out-Null
try {
    $publish = Join-Path $temporary 'publish'
    dotnet publish (Join-Path $PSScriptRoot 'Functions.csproj') -c Release -o $publish --verbosity quiet
    if ($LASTEXITCODE -ne 0) { throw 'Function publish failed.' }
    $parameters = @{
        location=$c.Location;name=$c.FunctionAppName;tenantId=$c.TenantId;mcpApplicationId=$registration.appId
        backendApplicationId=$c.BackendApplicationId;backendScopeName=$c.ScopeName;principalClaim=$c.PrincipalClaim
        allowedClientIds=@($c.AllowedClientIds);alfrescoBaseUrl=$c.AlfrescoBaseUrl.TrimEnd('/')
        networkResourceGroup=$c.NetworkResourceGroup;vnetName=$c.VnetName;integrationSubnetName=$c.IntegrationSubnetName;storageSubnetName=$c.StorageSubnetName
    }
    $parameterFile = Join-Path $temporary 'parameters.json'
    $document = @{parameters=@{}}
    foreach ($key in $parameters.Keys) { $document.parameters[$key]=@{value=$parameters[$key]} }
    $document | ConvertTo-Json -Depth 20 | Set-Content $parameterFile
    $deployment = az deployment group create -g $c.ResourceGroup --name alfresco-flex `
        --template-file (Join-Path $PSScriptRoot 'main.bicep') --parameters "@$parameterFile" -o json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Flex infrastructure deployment failed.' }
    $subject = $deployment.properties.outputs.identityPrincipalId.value
    $credentials = Graph Get "applications/$($registration.id)/federatedIdentityCredentials"
    $existing = @($credentials.value | Where-Object { $_.name -eq 'managed-identity' })
    $body = @{issuer="https://login.microsoftonline.com/$($c.TenantId)/v2.0";subject=$subject;audiences=@('api://AzureADTokenExchange')}
    if ($existing.Count) { Graph Patch "applications/$($registration.id)/federatedIdentityCredentials/$($existing[0].id)" $body | Out-Null }
    else { $body.name='managed-identity';Graph Post "applications/$($registration.id)/federatedIdentityCredentials" $body | Out-Null }
    $armToken = az account get-access-token --resource https://management.azure.com --query accessToken -o tsv
    if ($LASTEXITCODE -ne 0) { throw 'ARM authentication failed.' }
    $auth = Invoke-RestMethod -Uri "https://management.azure.com/subscriptions/$($c.SubscriptionId)/resourceGroups/$($c.ResourceGroup)/providers/Microsoft.Web/sites/$($c.FunctionAppName)/config/authsettingsV2?api-version=2024-04-01" -Headers @{Authorization="Bearer $armToken"}
    if (-not $auth.properties.platform.enabled -or -not $auth.properties.globalValidation.requireAuthentication -or $auth.properties.globalValidation.unauthenticatedClientAction -ne 'Return401') { throw 'EasyAuth must be enforced before publishing.' }
    $zip = Join-Path $temporary 'functions.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($publish, $zip)
    az functionapp deployment source config-zip -g $c.ResourceGroup -n $c.FunctionAppName --src $zip --build-remote false --timeout 600 -o none
    if ($LASTEXITCODE -ne 0) { throw 'Function deployment failed.' }
    Write-Output "Grant backend API administrator consent to application: $($registration.appId)"
    Write-Output "Client scope: api://$($registration.appId)/mcp_access"
    Write-Output "MCP endpoint: $($deployment.properties.outputs.endpoint.value)"
} finally {
    Remove-Item -LiteralPath $temporary -Recurse -Force
}
