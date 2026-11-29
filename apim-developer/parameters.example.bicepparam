using './main.bicep'

param location = 'westeurope'
param name = '<UNIQUE_APIM_NAME>'
param publisherEmail = 'administrator@example.com'
param publisherName = 'API Administrator'
param subnetId = '/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/<NETWORK_RG>/providers/Microsoft.Network/virtualNetworks/<VNET>/subnets/<APIM_SUBNET>'
param apiApplicationId = '<BACKEND_APP_ID>'
param allowedClientIds = ['<MCP_CLIENT_APP_ID>']
param principalClaim = '<PRINCIPAL_CLAIM>'
param alfrescoBaseUrl = 'https://alfresco.example.com/alfresco'
param apiPrefix = 'alfresco'
