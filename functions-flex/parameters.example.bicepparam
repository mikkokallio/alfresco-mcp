using './main.bicep'

param location = 'westeurope'
param name = '<UNIQUE_FUNCTION_NAME>'
param backendApplicationId = '<BACKEND_APP_ID>'
param backendScopeId = '<ALF_ACCESS_SCOPE_ID>'
param allowedClientIds = ['<MCP_CLIENT_APP_ID>']
param principalClaim = '<PRINCIPAL_CLAIM>'
param alfrescoBaseUrl = 'https://alfresco.example.com/alfresco'
param networkResourceGroup = '<NETWORK_RG>'
param vnetName = '<VNET>'
param integrationSubnetName = '<FUNCTIONS_SUBNET>'
param storageSubnetName = '<PRIVATE_ENDPOINT_SUBNET>'
