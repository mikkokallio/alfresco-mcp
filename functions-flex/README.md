# Functions Flex

Low-cost, usage-based managed hosting with native MCP triggers and C# handlers. **Deploy this option or APIM Developer, not both.**

Complete the [shared setup](../README.md#shared-setup).

For the verified end-user OAuth connection, agent publication and sharing
steps, see [Copilot Studio and Microsoft 365 Copilot](copilot-studio.md).

## Requirements

- .NET 10 SDK.
- Azure CLI for code publishing; Bicep deployment additionally requires CLI 2.73+ and Bicep 0.36.1+.
- Dedicated integration subnet delegated to `Microsoft.App/environments`; separate private-endpoint subnet. The VNet must resolve storage private DNS zones; do not create conflicting zones/links.
- **Role Based Access Control Administrator** on the resource group for storage role assignments, in addition to the shared Azure permissions.
- Permission to create Entra applications, service principals and federated credentials; an authorized consent administrator grants the delegated backend permission.

## Azure portal

1. Create a **User Assigned Managed Identity** in the application resource group. Record its client ID and principal (object) ID.
2. Create a **Storage account**, **Standard / LRS**, minimum TLS 1.2; disable anonymous blob access. Create a private `deploymentpackages` blob container, then disable storage-account key access. Under **Access control (IAM)**, assign the identity **Storage Blob Data Owner** and **Storage Queue Data Contributor** on this account.
3. Under storage **Networking**, disable public access and create **blob** and **queue** private endpoints in the private-endpoint subnet. Enable private DNS integration and link both zones to the VNet. Custom DNS must resolve these zones through Azure DNS/private resolvers.
4. Create **Function App > Flex Consumption**, Linux, **.NET isolated / 10**, **512 MB**. Select this storage account; use **Managed identity** storage authentication with the identity from step 1. Enable public app access and VNet integration on the delegated integration subnet. Disable Application Insights unless needed.
5. In the app's **Identity > User assigned**, confirm the identity is attached. Under **Deployment settings**, set deployment storage to this account's `deploymentpackages` container and storage authentication to **User assigned identity**. Under **Scale and concurrency**, set maximum instances to **2** and always-ready instances to **0**.
6. In **Microsoft Entra ID > App registrations**, create a separate single-tenant MCP application. In **Manifest**, set `api.requestedAccessTokenVersion=2`. Under **Expose an API**, set `api://<MCP_APP_ID>`, add enabled delegated scope `mcp_access`, then authorize each intended client for that scope.
7. Under the MCP app's **API permissions > Add a permission > My APIs**, select the Alfresco backend API and delegated `alf_access`. Grant administrator consent. Under **Certificates & secrets > Federated credentials > Add credential > Other issuer**, set:

   | Field | Value |
   |---|---|
   | Issuer | `https://login.microsoftonline.com/<TENANT_ID>/v2.0` |
   | Subject | Managed identity's **principal/object ID**, not client ID |
   | Audience | `api://AzureADTokenExchange` |
   | Name | `managed-identity` |

8. Under Function App **Settings > Environment variables**, remove any connection-string `AzureWebJobsStorage` setting and add:

   | Setting | Value |
   |---|---|
   | `AzureWebJobsStorage__credential` | `managedidentity` |
   | `AzureWebJobsStorage__clientId`, `MI_CLIENT_ID` | Managed identity client ID |
   | `AzureWebJobsStorage__blobServiceUri` | `https://<STORAGE_NAME>.blob.core.windows.net` |
   | `AzureWebJobsStorage__queueServiceUri` | `https://<STORAGE_NAME>.queue.core.windows.net` |
   | `TENANT_ID` | Entra tenant ID |
   | `MCP_APP_ID` | MCP application ID |
   | `BACKEND_APP_ID` | Alfresco backend application ID |
   | `BACKEND_SCOPE_NAME` | `alf_access` |
   | `BACKEND_SCOPE` | `api://<BACKEND_APP_ID>/alf_access` |
   | `PRINCIPAL_CLAIM` | Shared username-mapping claim |
   | `ALLOWED_CLIENT_IDS` | Comma-separated client application IDs |
   | `ALFRESCO_BASE_URL` | `https://<ALFRESCO_HOST>/alfresco` |
   | `WEBSITE_AUTH_PRM_DEFAULT_WITH_SCOPES` | `api://<MCP_APP_ID>/mcp_access` |

9. Under **Authentication > Add identity provider > Microsoft**, use the existing MCP registration, issuer `https://login.microsoftonline.com/<TENANT_ID>/v2.0`, and allowed token audience `<MCP_APP_ID>`. Require authentication, return **HTTP 401** for unauthenticated requests, restrict client applications to the intended IDs, require HTTPS and disable the token store. No client secret is needed for bearer-token validation.
10. Publish the code below. Clients request `api://<MCP_APP_ID>/mcp_access` and call `https://<APP_HOSTNAME>/runtime/webhooks/mcp` with that bearer. Use the hostname from the app's **Overview**, not an assumed hostname.

C# requires local compilation; it cannot be authored in the portal. The native MCP transport intentionally permits keyless requests; **do not disable app authentication**.

## Bicep

Run from this folder:

```powershell
Copy-Item .\parameters.example.bicepparam .\parameters.bicepparam
# Fill in parameters.bicepparam. alfrescoBaseUrl includes /alfresco.
az deployment group create --subscription <SUBSCRIPTION_ID> --resource-group <RESOURCE_GROUP> --parameters .\parameters.bicepparam --query properties.outputs
```

Creates a 512-MB Linux FC1 app with zero always-ready instances, managed identity and private blob/queue storage. Creates a separate MCP API registration and managed-identity federation; no application secret.

[main.bicep](main.bicep) defines Azure resources; [application.bicep](application.bicep) and [entra.bicep](entra.bicep) define the Entra app, scope, client authorization, service principal and federation.

1. Grant administrator consent to the printed application's delegated `alf_access` permission.
2. If enterprise-app assignment is required, assign the intended users.
3. Clients request the printed `mcp_access` scope and send that bearer to the printed endpoint. OBO obtains an Alfresco-audience token for the same user.

## Publish code

After either provisioning method, run from this folder. These commands use Windows `tar` to include all build files:

```powershell
dotnet publish .\Functions.csproj -c Release -o .\publish
tar -a -cf functions.zip -C publish .
az functionapp deployment source config-zip --subscription <SUBSCRIPTION_ID> --resource-group <RESOURCE_GROUP> --name <FUNCTION_APP_NAME> --src .\functions.zip --build-remote false --timeout 600
```

Deploy only after authentication is configured. Remove the local `publish` directory and `functions.zip` after publishing. Rebuild and republish when updating code.

The native extension handles MCP transport/discovery; the C# handlers implement Alfresco calls and OBO. The protected-resource metadata helper is preview. Configure the client's OAuth flow explicitly.

For Bicep updates, rerun the same parameter file; Entra application identity is stable for the resource group and function name. When retiring either deployment, remove the resource group and separately remove the Entra enterprise application and app registration.
