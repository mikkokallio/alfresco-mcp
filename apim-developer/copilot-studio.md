# Copilot Studio with native APIM MCP

Connect a Copilot Studio agent to the [APIM Developer deployment](README.md)
with an independent OAuth connection for each end user.

```text
Studio agent
  -> end-user OAuth connection for the Alfresco API
  -> native APIM MCP + gateway token validation
  -> same delegated bearer forwarded to private Alfresco REST
  -> repository user mapping and document ACLs
```

There is **no Azure Function and no on-behalf-of token exchange** in this
route. The connector requests the Alfresco backend audience directly.

## What was verified

The isolated same-tenant lab passed actual Studio preview tool calls with
a non-admin user's own connection:

- `identity` returned `matchesAuthenticatedUser=true`, `isAdmin=false`.
- Search and retrieval returned the user's exact allowed document IDs.
- Direct attempts to read another user's plain-text content, PDF metadata
  and PDF text each returned 403, without restricted content.
- The extended lab discovered all eight read-only tools and retrieved TXT,
  PDF, Word, Excel and PowerPoint content. Folder browsing, PDF versions
  and rendition status also passed.

This repository still exposes only **`identity`, `search`, `fetch`**.
The five additional tools and PDF/Office rendition support are lab
extensions, **not included here**. Public `fetch` remains plain-text-only.
These results are not a production-scale retrieval benchmark or evidence
of Teams-specific tool execution.

## 1. Prepare the backend and OAuth client

Complete the [APIM setup](README.md) and shared Alfresco configuration.
Keep private routing and backend certificate validation intact.

1. Register a dedicated single-tenant confidential client for the Studio
   connector. Record its client ID and securely obtain a client-secret
   **value**, not the secret's ID. Record expiry and arrange rotation.
2. Add delegated permission
   `api://<BACKEND_APP_ID>/alf_access` on that client. Arrange consent for
   the intended users according to tenant policy; the lab used
   user-specific grants rather than tenant-wide consent.
3. On the backend resource application, authorize this client for
   `alf_access`. Include it in the APIM client allowlist in **both** the
   REST API and MCP frontend authentication policies. Preserve other
   intentionally authorized clients.
4. Users must already have enabled Alfresco accounts and appropriate
   repository ACLs. Do not grant administrator access to make tests pass.

Do not configure `mcp_access` or a Function's audience here. Those belong
to the separate [Functions route](../functions-flex/copilot-studio.md).

## 2. Create and authenticate the connector

In the intended Studio environment, add an MCP tool and create an
OAuth 2.0 connection using manual/static configuration:

| Field | Value |
|---|---|
| Name | A distinct name for this APIM connection |
| Server URL | Exact native MCP **Server URL** copied from APIM |
| Client ID | Dedicated Studio OAuth client ID |
| Client secret | That client's secret value, entered in the masked field |
| Authorization URL | `https://login.microsoftonline.com/<TENANT_ID>/oauth2/v2.0/authorize` |
| Token URL | `https://login.microsoftonline.com/<TENANT_ID>/oauth2/v2.0/token` |
| Refresh URL, if shown | Same tenant-specific token URL |
| Scopes | `api://<BACKEND_APP_ID>/alf_access offline_access` |

Use the **fully qualified** custom scope. In the actual first APIM
connection attempt, bare `alf_access` was interpreted as a Microsoft Graph
scope and failed with **AADSTS650053**. Do not add Graph permissions as a
workaround.

Save the connector, copy its **generated redirect URL**, and register that
exact URI on this client's **Authentication > Web** platform. Do not reuse
the Functions connector's callback. Finish authentication as the actual
non-admin test user.

For an existing connector, Power Automate exposes custom connectors under
**Connections > Custom connectors**. Its classic **Security** editor
displayed scopes comma-separated in the lab; preserve that editor's
format. Editing OAuth settings required re-entering the existing client
secret before **Update connector** could save the qualified scope.
Verify that saving succeeds; an edited field alone is not persistence.

Create the connection through the connector's **Test > New connection**
or **Create connection** action if Studio does not refresh its connection
list. Reopen the tool picker and select the existing connector instead
of creating duplicates.

## 3. Attach, save and publish

1. Select the existing MCP connector and the authenticated user connection.
2. Select **End-user account**, not maker-provided authentication.
3. Confirm `identity`, `search`, `fetch` are discovered and enabled.
4. Finish the tool dialog and save the agent.
5. To use the agent in M365, add the **Teams and Microsoft 365** channel
   with the intended availability, save, publish, and verify publication.
6. Start a fresh conversation with the agent rather than ordinary Copilot
   chat. Test the actual published client separately from Studio preview.

Use the [retrieval instructions and two-user acceptance
checklist](../functions-flex/copilot-studio.md#3-attach-save-and-publish),
but retain the APIM audience and token-forwarding architecture above.
`identity` is diagnostic, not a login step required before every request.
The connector carries OAuth authentication on each call.

Share both the agent (**Can use**) and connector definition (**Can view**)
with each intended recipient. Do not share the maker's authenticated
connection. Each recipient must create their own connection; check their
actual tool identity and reverse the allowed/denied document tests.

## Downstream impact

Adding Studio requires the dedicated OAuth client, consent, exact callback
and APIM client-allowlist entries. It does **not** require a Functions hop,
a separate authentication MCP tool, repository passwords, widened document
ACLs or browser login redirects from Alfresco.

APIM validates the delegated token and forwards the same bearer to the
private backend. The backend still validates the Alfresco audience and
maps the caller to its existing account. Source links remain private and
require backend network access and suitable authentication; a successful
tool call does not establish browser SSO.

Developer APIM is non-production and continues billing even when the
backend VM is stopped. Clean it up separately when testing is finished.
