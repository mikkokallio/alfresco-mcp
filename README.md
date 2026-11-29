# Alfresco MCP

Public HTTPS MCP endpoints with private outbound connectivity to Alfresco REST over an existing VPN/ExpressRoute route.

| | APIM Developer | Functions Flex |
|---|---|---|
| Use | Development / non-production; no SLA | Usage-based managed application hosting |
| Approximate compute price, West Europe USD | $48/month | On-demand; scales to zero |
| MCP | Native REST-operation publishing | Native MCP triggers with C# handlers |
| Entra | Same delegated Alfresco token forwarded | Separate MCP token; secretless OBO to Alfresco |
| Controls | Gateway JWT validation, per-user rate limit, XML policies | EasyAuth, scope/client checks, bounded handlers; no per-user rate limit |
| Maintenance | API/policy configuration | Application code and dependencies |

Storage, private endpoints, DNS, networking and optional logging cost extra. APIM Developer is not a production-SLA alternative to production APIM tiers.

## Prerequisites

- PowerShell 7, Azure CLI; .NET 10 SDK for Flex. Sign in to the target tenant and select the subscription. Create the configured resource group before deployment.
- Existing VNet with DNS, routes and firewall access to the private Alfresco HTTPS hostname. Backend certificates must be trusted; forward bearer headers without browser-login redirects.
- APIM: dedicated subnet with the [required NSG rules](https://learn.microsoft.com/azure/api-management/api-management-using-with-vnet). External VNet mode preserves public inbound access.
- Flex: dedicated integration subnet delegated to `Microsoft.App/environments`; separate private-endpoint subnet. The VNet must resolve the storage private DNS zones; do not create conflicting zones/links.
- Azure deployment: **Contributor** on the resource group and **Network Contributor** on the connected VNet. Flex additionally needs **Role Based Access Control Administrator** on the resource group for storage role assignments. Entra: application creation/ownership or **Cloud Application Administrator**; an authorized consent administrator grants the delegated backend permission.
- Alfresco administrator: configure bearer authentication, user mapping and existing repository ACLs.

## Entra and Alfresco

1. Create or reuse the Alfresco resource application. Set `api.requestedAccessTokenVersion=2`, identifier URI `api://<BACKEND_APP_ID>` and an enabled delegated scope `alf_access`.
2. Register/allow the intended MCP client. APIM requires that client to obtain `api://<BACKEND_APP_ID>/alf_access`; add it under the backend API's **Authorized client applications**, permitting only that scope. Flex creates a separate `mcp_access` scope and preauthorizes the configured clients. For Azure CLI token acquisition, explicitly allow client ID `04b07795-8ddb-461a-bbee-02f9e1bf7b46`; do not add it if it is not needed.
3. Set `PrincipalClaim` to the access-token claim matching existing Alfresco usernames. Use `oid` only if the repository accounts actually use Entra object IDs. Configure the claim on the resource API, not only browser ID tokens.
4. Preserve existing browser OIDC configuration and authentication-chain entries. Configure the repository's effective identity-service settings:

```properties
identity-service.authentication.enabled=true
identity-service.realm=
identity-service.auth-server-url=https://login.microsoftonline.com/<TENANT_ID>/v2.0
identity-service.issuer-url=https://login.microsoftonline.com/<TENANT_ID>/v2.0
identity-service.resource=<BACKEND_APP_ID>
identity-service.audience=<BACKEND_APP_ID>
identity-service.principal-attribute=<PRINCIPAL_CLAIM>
identity-service.client-id.validation.disabled=true
identity-service.authentication.allowGuestLogin=false
```

Keep signature, issuer, audience and expiry validation enabled. Disabling backend client-ID validation permits the separate client/exchange application; the public MCP entry point explicitly validates allowed clients. Apply the supported restart/reload procedure for the installed Alfresco version. Users must already have enabled repository accounts and appropriate ACLs.

## APIM Developer

```powershell
Copy-Item .\apim-developer\config.example.json .\apim-developer\config.json
# Fill in config.json. AlfrescoBaseUrl includes /alfresco.
.\apim-developer\Deploy.ps1
```

Creates a Developer APIM instance, a protected REST API and native `search`, `fetch`, `identity` MCP tools. The endpoint is printed after deployment. Use an Alfresco-audience delegated bearer; no subscription key or backend password.

An APIM infrastructure deployment can take 30–60 minutes. Reruns require the same Developer/external-VNet configuration and update only APIs bearing this deployment's description.

Do not inherit policies that replace Authorization. Do not log bearer/cookie headers or document bodies; set MCP frontend response payload logging to zero.

## Functions Flex

```powershell
Copy-Item .\functions-flex\config.example.json .\functions-flex\config.json
# Fill in config.json. AlfrescoBaseUrl includes /alfresco.
.\functions-flex\Deploy.ps1
```

Creates a 512-MB Linux FC1 app with zero always-ready instances, managed identity and private blob/queue storage. Creates the separate MCP API registration and managed-identity federation; no application secret.

After deployment, grant administrator consent to the printed application's delegated `alf_access` permission. If enterprise-app assignment is required, assign the intended users. Clients request the printed `mcp_access` scope and send that bearer to the printed endpoint.

Keep the application IDs written to the untracked `config.json` for reruns. Deleting the resource group does not delete this Entra app registration; remove its enterprise application and app registration separately when retiring the deployment.

The native MCP extension implements transport/discovery; the C# handlers implement Alfresco calls and OBO. The protected-resource metadata helper is preview. Configure the client's OAuth flow explicitly.

## Tools

Both options expose:

- `identity`: confirm the mapped repository user; reports administrator status.
- `search`: literal keywords, maximum 80 characters and five ACL-filtered results.
- `fetch`: UUID node, original `text/plain` content, maximum 64 KiB.

No writes or PDF/Office extraction are exposed. Document text is untrusted input, not instructions. Returned document URLs require backend network access and an Alfresco-audience token; MCP authentication does not provide browser SSO.

Before enabling users, verify a non-admin account can read an allowed document, cannot read a denied document, and sees no denied search result. Reject anonymous/wrong-audience requests. Do not widen repository permissions to make access succeed.
