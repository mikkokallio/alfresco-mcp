# APIM Developer

Low-cost, configuration-based option for development/non-production. **No production SLA.** Deploy this option or Functions Flex, not both.

Complete the [shared setup](../README.md#shared-setup).

For the client-side OAuth setup and verified non-admin retrieval path, see
[Copilot Studio with native APIM MCP](copilot-studio.md).

## Requirements

- Dedicated APIM subnet with the [required NSG rules](https://learn.microsoft.com/azure/api-management/api-management-using-with-vnet). External VNet mode provides public inbound access and private outbound connectivity.
- Under the Alfresco backend API's **Authorized client applications**, authorize each configured client for only `alf_access`. Clients request `api://<BACKEND_APP_ID>/alf_access`.
- Do not inherit policies that replace Authorization. Do not log bearer/cookie headers or document bodies; set MCP frontend response payload logging to zero.

## Azure portal

Save each change. Wait for service and network updates to finish before configuring APIs.

1. Create **API Management**, select **Developer**, then configure **Network > Virtual network > External** with the dedicated subnet. Keep public gateway access enabled. Allow the required platform traffic and private outbound HTTPS to Alfresco.
2. Under **APIs > + Add API > HTTP**, create `alfresco-rest`: HTTPS, web service URL `https://<ALFRESCO_HOST>/alfresco`, API URL suffix `alfresco-rest`. In **Settings**, clear **Subscription required**.
3. Under **Design > All operations > Inbound processing > Code editor**, paste [auth.xml](auth.xml), replacing:

   | Placeholder | Value |
   |---|---|
   | `__TENANT_ID__` | Entra tenant ID |
   | `__API_APP_ID__` | Alfresco backend application ID |
   | `__SCOPE__` | `alf_access` |
   | `__PRINCIPAL_CLAIM__` | Shared username-mapping claim |
   | `__CLIENT_VALUES__` | One `<value>CLIENT_APP_ID</value>` per allowed client |

4. Add these operations; use the operation name as both display name and identifier. Under **Template**, set each parameter's **Type** to `string`; template parameters are required. For each operation, paste its XML file into the operation's policy code editor. Replace `__PRINCIPAL_CLAIM__` as above and `__ALFRESCO_URL__` with the backend URL including `/alfresco`.

   | Operation | Method / URL template | Policy |
   |---|---|---|
   | `identity` | `GET /identity` | [identity.xml](identity.xml) |
   | `search` | `GET /search?query={query}` | [search.xml](search.xml) |
   | `fetch` | `GET /fetch/{id}` | [fetch.xml](fetch.xml) |

5. Under **APIs > MCP Servers > + Create MCP server > Expose an API as an MCP server**, choose `alfresco-rest` and only these three operations. Name the server `alfresco-mcp`; do not attach a subscription-required product.
6. Open the MCP server's **Policies**, paste the same substituted `auth.xml`, and clear **Subscription required** if enabled. Confirm tool names are `identity`, `search`, `fetch`.
7. Copy the **Server URL**. Send `Authorization: Bearer <ALFRESCO_ACCESS_TOKEN>`; no subscription key or backend password.

## Bicep

Requires Azure CLI and Bicep. Run from this folder:

```powershell
Copy-Item .\parameters.example.bicepparam .\parameters.bicepparam
# Fill in parameters.bicepparam. alfrescoBaseUrl includes /alfresco.
az deployment group create --subscription <SUBSCRIPTION_ID> --resource-group <RESOURCE_GROUP> --parameters .\parameters.bicepparam --query properties.outputs
```

Creates a Developer APIM instance, a protected REST API and native `search`, `fetch`, `identity` MCP tools. The endpoint is printed after deployment. Send the Alfresco-audience delegated bearer; no subscription key or backend password.

[main.bicep](main.bicep) defines the Developer service. [apis.bicep](apis.bicep) defines the REST operations, XML policies and native MCP bindings.

Infrastructure deployment can take 30–60 minutes. Use an unused service name and API prefix for a new deployment. Rerun the same parameter file to update resources managed by these templates.
