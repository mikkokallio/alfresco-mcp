extension microsoftGraph

param name string
param backendApplicationId string
param backendScopeId string
var scopeId = guid(resourceGroup().id, name, 'mcp_access')
var uniqueName = guid(resourceGroup().id, name, 'mcp')

resource application 'Microsoft.Graph/applications@v1.0' = {
  uniqueName: uniqueName
  displayName: 'alfresco-mcp-${name}'
  signInAudience: 'AzureADMyOrg'
  api: {
    requestedAccessTokenVersion: 2
    oauth2PermissionScopes: [{
      id: scopeId
      value: 'mcp_access'
      type: 'User'
      isEnabled: true
      adminConsentDisplayName: 'Read Alfresco'
      adminConsentDescription: 'Read Alfresco as the signed-in user.'
      userConsentDisplayName: 'Read Alfresco'
      userConsentDescription: 'Read Alfresco as you.'
    }]
  }
  requiredResourceAccess: [{
    resourceAppId: backendApplicationId
    resourceAccess: [{ id: backendScopeId, type: 'Scope' }]
  }]
}

output applicationId string = application.appId
output scopeId string = scopeId
