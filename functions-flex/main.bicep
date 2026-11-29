param location string
param name string
param backendApplicationId string
param backendScopeId string
param backendScopeName string = 'alf_access'
param principalClaim string
@minLength(1)
param allowedClientIds array
param alfrescoBaseUrl string
param networkResourceGroup string
param vnetName string
param integrationSubnetName string
param storageSubnetName string

var storageName = 'st${uniqueString(resourceGroup().id, name)}'
var networkId = resourceId(networkResourceGroup, 'Microsoft.Network/virtualNetworks', vnetName)

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${name}-identity'
  location: location
}

module entra './entra.bicep' = {
  name: '${name}-entra'
  params: {
    name: name
    backendApplicationId: backendApplicationId
    backendScopeId: backendScopeId
    allowedClientIds: allowedClientIds
    identityPrincipalId: identity.properties.principalId
  }
}

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    publicNetworkAccess: 'Disabled'
  }
}
resource blob 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
}
resource packageContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blob
  name: 'deploymentpackages'
  properties: { publicAccess: 'None' }
}
var roleIds = [
  'b7e6dc6d-f1e8-4753-8033-0f276bb0955b'
  '974c5e8b-45b9-4653-ba55-5f855dd0fb88'
]
resource storageRoles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for role in roleIds: {
  name: guid(storage.id, identity.id, role)
  scope: storage
  properties: {
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', role)
  }
}]
var services = ['blob', 'queue']
resource dnsZones 'Microsoft.Network/privateDnsZones@2020-06-01' = [for service in services: {
  name: 'privatelink.${service}.core.windows.net'
  location: 'global'
}]
resource dnsLinks 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = [for (service, i) in services: {
  parent: dnsZones[i]
  name: '${name}-storage'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: networkId }
  }
}]
resource endpoints 'Microsoft.Network/privateEndpoints@2024-05-01' = [for service in services: {
  name: '${name}-${service}'
  location: location
  properties: {
    subnet: { id: '${networkId}/subnets/${storageSubnetName}' }
    privateLinkServiceConnections: [{
      name: service
      properties: {
        privateLinkServiceId: storage.id
        groupIds: [service]
      }
    }]
  }
}]
resource zoneGroups 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = [for (service, i) in services: {
  parent: endpoints[i]
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [{
      name: service
      properties: { privateDnsZoneId: dnsZones[i].id }
    }]
  }
}]
resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: '${name}-plan'
  location: location
  kind: 'functionapp'
  sku: { name: 'FC1', tier: 'FlexConsumption' }
  properties: { reserved: true }
}
resource app 'Microsoft.Web/sites@2024-04-01' = {
  name: name
  location: location
  kind: 'functionapp,linux'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    serverFarmId: plan.id
    reserved: true
    httpsOnly: true
    publicNetworkAccess: 'Enabled'
    virtualNetworkSubnetId: '${networkId}/subnets/${integrationSubnetName}'
    functionAppConfig: {
      runtime: { name: 'dotnet-isolated', version: '10.0' }
      scaleAndConcurrency: { instanceMemoryMB: 512, maximumInstanceCount: 2 }
      deployment: {
        storage: {
          type: 'blobContainer'
          value: '${storage.properties.primaryEndpoints.blob}deploymentpackages'
          authentication: { type: 'UserAssignedIdentity', userAssignedIdentityResourceId: identity.id }
        }
      }
    }
    siteConfig: {
      appSettings: [
        { name: 'AzureWebJobsStorage__credential', value: 'managedidentity' }
        { name: 'AzureWebJobsStorage__clientId', value: identity.properties.clientId }
        { name: 'AzureWebJobsStorage__blobServiceUri', value: storage.properties.primaryEndpoints.blob }
        { name: 'AzureWebJobsStorage__queueServiceUri', value: storage.properties.primaryEndpoints.queue }
        { name: 'TENANT_ID', value: tenant().tenantId }
        { name: 'MCP_APP_ID', value: entra.outputs.applicationId }
        { name: 'MI_CLIENT_ID', value: identity.properties.clientId }
        { name: 'BACKEND_APP_ID', value: backendApplicationId }
        { name: 'BACKEND_SCOPE_NAME', value: backendScopeName }
        { name: 'BACKEND_SCOPE', value: 'api://${backendApplicationId}/${backendScopeName}' }
        { name: 'PRINCIPAL_CLAIM', value: principalClaim }
        { name: 'ALLOWED_CLIENT_IDS', value: join(allowedClientIds, ',') }
        { name: 'ALFRESCO_BASE_URL', value: alfrescoBaseUrl }
        { name: 'WEBSITE_AUTH_PRM_DEFAULT_WITH_SCOPES', value: entra.outputs.clientScope }
      ]
    }
  }
  dependsOn: [storageRoles, zoneGroups, dnsLinks, packageContainer]
}
resource auth 'Microsoft.Web/sites/config@2024-04-01' = {
  parent: app
  name: 'authsettingsV2'
  properties: {
    platform: { enabled: true, runtimeVersion: '~1' }
    globalValidation: {
      requireAuthentication: true
      unauthenticatedClientAction: 'Return401'
      redirectToProvider: 'azureactivedirectory'
    }
    identityProviders: {
      azureActiveDirectory: {
        enabled: true
        registration: {
          clientId: entra.outputs.applicationId
          openIdIssuer: '${environment().authentication.loginEndpoint}${tenant().tenantId}/v2.0'
        }
        validation: {
          allowedAudiences: [entra.outputs.applicationId]
          defaultAuthorizationPolicy: { allowedApplications: allowedClientIds }
        }
      }
    }
    httpSettings: { requireHttps: true }
    login: { tokenStore: { enabled: false } }
  }
}
output identityPrincipalId string = identity.properties.principalId
output functionAppName string = app.name
output mcpApplicationId string = entra.outputs.applicationId
output clientScope string = entra.outputs.clientScope
output endpoint string = 'https://${app.properties.defaultHostName}/runtime/webhooks/mcp'
