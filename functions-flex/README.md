# Functions Flex

Low-cost, usage-based managed hosting with native MCP triggers and C# handlers. **Deploy this option or APIM Developer, not both.**

Complete the [shared setup](../README.md#shared-setup).

## Requirements

- .NET 10 SDK.
- Dedicated integration subnet delegated to `Microsoft.App/environments`; separate private-endpoint subnet. The VNet must resolve storage private DNS zones; do not create conflicting zones/links.
- **Role Based Access Control Administrator** on the resource group for storage role assignments, in addition to the shared Azure permissions.
- Permission to create Entra applications, service principals and federated credentials; an authorized consent administrator grants the delegated backend permission.

## Deploy

Run from this folder:

```powershell
Copy-Item .\config.example.json .\config.json
# Fill in config.json. AlfrescoBaseUrl includes /alfresco.
.\Deploy.ps1
```

Creates a 512-MB Linux FC1 app with zero always-ready instances, managed identity and private blob/queue storage. Creates a separate MCP API registration and managed-identity federation; no application secret.

1. Grant administrator consent to the printed application's delegated `alf_access` permission.
2. If enterprise-app assignment is required, assign the intended users.
3. Clients request the printed `mcp_access` scope and send that bearer to the printed endpoint. OBO obtains an Alfresco-audience token for the same user.

The native extension handles MCP transport/discovery; the C# handlers implement Alfresco calls and OBO. The protected-resource metadata helper is preview. Configure the client's OAuth flow explicitly.

Keep the application IDs written to the untracked `config.json` for reruns. When retiring the deployment, remove the resource group and separately remove the Entra enterprise application and app registration.
