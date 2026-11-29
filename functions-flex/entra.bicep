extension microsoftGraph

param name string
param backendApplicationId string
param backendScopeId string
param allowedClientIds array
param identityPrincipalId string

module registration './application.bicep' = {
  name: '${name}-registration'
  params: {
    name: name
    backendApplicationId: backendApplicationId
    backendScopeId: backendScopeId
  }
}

resource application 'Microsoft.Graph/applications@v1.0' = {
  uniqueName: guid(resourceGroup().id, name, 'mcp')
  displayName: 'alfresco-mcp-${name}'
  identifierUris: ['api://${registration.outputs.applicationId}']
  api: {
    preAuthorizedApplications: [for clientId in allowedClientIds: {
      appId: clientId
      delegatedPermissionIds: [registration.outputs.scopeId]
    }]
  }

  resource federation 'federatedIdentityCredentials@v1.0' = {
    name: '${application.uniqueName}/managed-identity'
    issuer: '${environment().authentication.loginEndpoint}${tenant().tenantId}/v2.0'
    subject: identityPrincipalId
    audiences: ['api://AzureADTokenExchange']
  }
}

resource principal 'Microsoft.Graph/servicePrincipals@v1.0' = {
  appId: application.appId
}

output applicationId string = application.appId
output clientScope string = 'api://${application.appId}/mcp_access'
