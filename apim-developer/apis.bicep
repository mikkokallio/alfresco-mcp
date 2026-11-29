param serviceName string
param tenantId string
param apiApplicationId string
@minLength(1)
param allowedClientIds array
param scopeName string = 'alf_access'
param principalClaim string
param alfrescoBaseUrl string
param apiPrefix string

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: serviceName
}

var clientValues = join(map(allowedClientIds, client => '<value>${client}</value>'), '')
var tenantPolicy = replace(loadTextContent('./auth.xml'), '__TENANT_ID__', tenantId)
var audiencePolicy = replace(tenantPolicy, '__API_APP_ID__', apiApplicationId)
var scopePolicy = replace(audiencePolicy, '__SCOPE__', scopeName)
var clientPolicy = replace(scopePolicy, '__CLIENT_VALUES__', clientValues)
var authPolicy = replace(clientPolicy, '__PRINCIPAL_CLAIM__', principalClaim)

resource rest 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: '${apiPrefix}-rest'
  properties: {
    displayName: 'Alfresco REST'
    description: 'Alfresco delegated MCP.'
    path: '${apiPrefix}-rest'
    type: 'http'
    protocols: ['https']
    serviceUrl: alfrescoBaseUrl
    subscriptionRequired: false
  }
}

resource restAuth 'Microsoft.ApiManagement/service/apis/policies@2025-09-01-preview' = {
  parent: rest
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: authPolicy
  }
}

var definitions = [
  {
    name: 'identity'
    description: 'Confirm mapped repository identity and administrator status.'
    url: '/identity'
    parameters: []
    policy: loadTextContent('./identity.xml')
  }
  {
    name: 'search'
    description: 'Literal keywords, 1-80 characters; up to five authorized documents.'
    url: '/search?query={query}'
    parameters: [{ name: 'query', type: 'string', required: true }]
    policy: loadTextContent('./search.xml')
  }
  {
    name: 'fetch'
    description: 'Read original text/plain document, maximum 64 KiB.'
    url: '/fetch/{id}'
    parameters: [{ name: 'id', type: 'string', required: true }]
    policy: loadTextContent('./fetch.xml')
  }
]

resource operations 'Microsoft.ApiManagement/service/apis/operations@2025-09-01-preview' = [for operation in definitions: {
  parent: rest
  name: operation.name
  properties: {
    displayName: operation.name
    description: operation.description
    method: 'GET'
    urlTemplate: operation.url
    templateParameters: operation.parameters
    responses: [{
      statusCode: 200
      representations: [{ contentType: 'application/json' }]
    }]
  }
  dependsOn: [restAuth]
}]

resource operationPolicies 'Microsoft.ApiManagement/service/apis/operations/policies@2025-09-01-preview' = [for (operation, i) in definitions: {
  parent: operations[i]
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: replace(replace(operation.policy, '__PRINCIPAL_CLAIM__', principalClaim), '__ALFRESCO_URL__', alfrescoBaseUrl)
  }
}]

resource mcp 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: '${apiPrefix}-mcp'
  properties: {
    displayName: 'Alfresco MCP'
    description: 'Alfresco delegated MCP.'
    path: '${apiPrefix}-mcp'
    type: 'mcp'
    protocols: ['https']
    subscriptionRequired: false
  }
}

resource mcpAuth 'Microsoft.ApiManagement/service/apis/policies@2025-09-01-preview' = {
  parent: mcp
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: authPolicy
  }
}

@batchSize(1)
resource tools 'Microsoft.ApiManagement/service/apis/tools@2025-09-01-preview' = [for (operation, i) in definitions: {
  parent: mcp
  name: '${apiPrefix}-${operation.name}'
  properties: {
    displayName: operation.name
    description: operation.description
    operationId: operations[i].id
  }
  dependsOn: [mcpAuth, operationPolicies]
}]
