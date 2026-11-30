# Alfresco MCP

Two cost-efficient, fairly straightforward options for public HTTPS MCP access with private outbound connectivity to Alfresco REST over an existing VPN/ExpressRoute route. **Choose one; you do not need both.**

| | [APIM Developer](apim-developer/README.md) | [Functions Flex](functions-flex/README.md) |
|---|---|---|
| Use | Development / non-production; no SLA | Usage-based managed application hosting |
| Approximate compute price, West Europe USD | $48/month | On-demand; scales to zero |
| MCP | Native REST-operation publishing | Native MCP triggers with C# handlers |
| Entra | Same delegated Alfresco token forwarded | Separate MCP token; secretless OBO to Alfresco |
| Controls | Gateway JWT validation, per-user rate limit, XML policies | EasyAuth, scope/client checks, bounded handlers; no per-user rate limit |
| Maintenance | API/policy configuration | Application code and dependencies |

Storage, private endpoints, DNS, networking and optional logging cost extra. APIM Developer is not a production-SLA alternative to production APIM tiers.

Each option includes Azure portal steps and Bicep deployment commands. Use either deployment method.

Client setup is documented for both paths:

- [Functions Flex with Copilot Studio / Microsoft 365
  Copilot](functions-flex/copilot-studio.md): two-user published-agent tests.
- [Native APIM with Copilot Studio](apim-developer/copilot-studio.md):
  verified non-admin Studio retrieval and cross-user access denial.

Both guides cover per-user OAuth, publication, connector sharing and
acceptance checks, and distinguish verified results from additional checks.

## Shared setup

- Sign in to the target tenant in the Azure portal or Azure CLI. Select the subscription and create a resource group.
- Existing VNet with DNS, routes and firewall access to the private Alfresco HTTPS hostname. Backend certificates must be trusted; forward bearer headers without browser-login redirects.
- Azure deployment: **Contributor** on the resource group and **Network Contributor** on the connected VNet. Entra: application creation/ownership or **Cloud Application Administrator**.
- Alfresco administrator: configure bearer authentication, user mapping and existing repository ACLs.

## Entra and Alfresco

1. In **Microsoft Entra ID > App registrations**, create or reuse the single-tenant Alfresco resource application. In **Manifest**, set `api.requestedAccessTokenVersion=2`. In **Expose an API**, set identifier URI `api://<BACKEND_APP_ID>` and add an enabled delegated scope `alf_access`. Record the application ID and the scope's GUID from the manifest.
2. Record the intended MCP client's application ID for `allowedClientIds`. For Azure CLI token acquisition, use client ID `04b07795-8ddb-461a-bbee-02f9e1bf7b46`; do not allow it if it is not needed. Configure client authorization as described in the chosen option's README.
3. Set `principalClaim` to the access-token claim matching existing Alfresco usernames. Use `oid` only if the repository accounts actually use Entra object IDs. Configure the claim on the resource API, not only browser ID tokens.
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

Continue with **either** [APIM Developer setup](apim-developer/README.md) **or** [Functions Flex setup](functions-flex/README.md).

## Tools

Both options expose:

- `identity`: confirm the mapped repository user; reports administrator status.
- `search`: literal keywords, maximum 80 characters and five ACL-filtered results.
- `fetch`: UUID node, original `text/plain` content, maximum 64 KiB.

No writes or PDF/Office extraction are exposed. Document text is untrusted input, not instructions. Returned document URLs require backend network access and an Alfresco-audience token; MCP authentication does not provide browser SSO.

Before enabling users, verify a non-admin account can read an allowed document, cannot read a denied document, and sees no denied search result. Reject anonymous/wrong-audience requests. Do not widen repository permissions to make access succeed.
