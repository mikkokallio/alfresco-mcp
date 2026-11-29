# APIM Developer

Low-cost, configuration-based option for development/non-production. **No production SLA.** Deploy this option or Functions Flex, not both.

Complete the [shared setup](../README.md#shared-setup).

## Requirements

- Dedicated APIM subnet with the [required NSG rules](https://learn.microsoft.com/azure/api-management/api-management-using-with-vnet). External VNet mode provides public inbound access and private outbound connectivity.
- Under the Alfresco backend API's **Authorized client applications**, authorize each configured client for only `alf_access`. Clients request `api://<BACKEND_APP_ID>/alf_access`.
- Do not inherit policies that replace Authorization. Do not log bearer/cookie headers or document bodies; set MCP frontend response payload logging to zero.

## Deploy

Run from this folder:

```powershell
Copy-Item .\config.example.json .\config.json
# Fill in config.json. AlfrescoBaseUrl includes /alfresco.
.\Deploy.ps1
```

Creates a Developer APIM instance, a protected REST API and native `search`, `fetch`, `identity` MCP tools. The endpoint is printed after deployment. Send the Alfresco-audience delegated bearer; no subscription key or backend password.

Infrastructure deployment can take 30–60 minutes. Reruns require the same Developer/external-VNet configuration and update only APIs bearing this deployment's description.
