param location string
param name string
param publisherEmail string
param publisherName string
param subnetId string
param apiApplicationId string
param allowedClientIds array
param scopeName string = 'alf_access'
param principalClaim string
param alfrescoBaseUrl string
param apiPrefix string = 'alfresco'

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: name
  location: location
  sku: {
    name: 'Developer'
    capacity: 1
  }
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
    virtualNetworkType: 'External'
    virtualNetworkConfiguration: {
      subnetResourceId: subnetId
    }
    publicNetworkAccess: 'Enabled'
  }
}

module apis './apis.bicep' = {
  name: '${apiPrefix}-apis'
  params: {
    serviceName: apim.name
    tenantId: tenant().tenantId
    apiApplicationId: apiApplicationId
    allowedClientIds: allowedClientIds
    scopeName: scopeName
    principalClaim: principalClaim
    alfrescoBaseUrl: alfrescoBaseUrl
    apiPrefix: apiPrefix
  }
}

output endpoint string = '${apim.properties.gatewayUrl}/${apiPrefix}-mcp/mcp'
