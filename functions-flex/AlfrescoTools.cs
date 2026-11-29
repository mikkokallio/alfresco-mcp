using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Azure.Core;
using Azure.Identity;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Extensions.Mcp;
using Microsoft.Extensions.Logging;

public sealed class AlfrescoTools(ILogger<AlfrescoTools> logger)
{
    const string Core = "/api/-default-/public/alfresco/versions/1";
    static readonly HttpClient Http = new(new HttpClientHandler { UseCookies = false, AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(35) };
    static readonly Lazy<ManagedIdentityCredential> Identity = new(() =>
        new(ManagedIdentityId.FromUserAssignedClientId(Setting("MI_CLIENT_ID"))));
    static string Setting(string name) => Environment.GetEnvironmentVariable(name) ?? throw new InvalidOperationException("Configuration unavailable.");
    sealed record Caller(string Token, string Principal);
    sealed class Failure(int status, string message) : Exception(message) { public int Status { get; } = status; }
    static JsonElement Claims(string token) {
        var part = token.Split('.')[1].Replace('-', '+').Replace('_', '/');
        using var document = JsonDocument.Parse(Convert.FromBase64String(part.PadRight((part.Length + 3) / 4 * 4, '=')));
        return document.RootElement.Clone();
    }
    static string Claim(JsonElement claims, string name) => claims.TryGetProperty(name, out var value) ? value.GetString() ?? "" : "";
    static async Task<Caller> Authenticate(ToolInvocationContext context, CancellationToken cancellation) {
        // EasyAuth verifies token signatures and removes spoofed principal headers before dispatch.
        if (!context.TryGetHttpTransport(out var transport) || transport is null ||
            !transport.Headers.TryGetValue("X-MS-CLIENT-PRINCIPAL", out var principal) || string.IsNullOrEmpty(principal) ||
            !transport.Headers.TryGetValue("Authorization", out var authorization) ||
            !authorization.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            throw new Failure(401, "Validated delegated bearer required.");
        var token = authorization[7..];
        var claims = Claims(token);
        var tenant = Setting("TENANT_ID");
        var app = Setting("MCP_APP_ID");
        var user = Claim(claims, "oid");
        if (Claim(claims, "iss") != $"https://login.microsoftonline.com/{tenant}/v2.0" ||
            Claim(claims, "tid") != tenant || Claim(claims, "aud") != app || string.IsNullOrEmpty(user) ||
            !Claim(claims, "scp").Split(' ').Contains("mcp_access") ||
            !Setting("ALLOWED_CLIENT_IDS").Split(',').Contains(Claim(claims, "azp")) ||
            claims.GetProperty("exp").GetInt64() <= DateTimeOffset.UtcNow.ToUnixTimeSeconds())
            throw new Failure(403, "Caller not authorized.");
        var credential = new OnBehalfOfCredential(tenant, app,
            async ct => (await Identity.Value.GetTokenAsync(new TokenRequestContext(["api://AzureADTokenExchange/.default"]), ct)).Token, token);
        AccessToken exchanged;
        try { exchanged = await credential.GetTokenAsync(new TokenRequestContext([Setting("BACKEND_SCOPE")]), cancellation); }
        catch (Exception ex) when (ex is AuthenticationFailedException or CredentialUnavailableException) {
            throw new Failure(502, "Delegated backend token exchange failed.");
        }
        var backend = Claims(exchanged.Token);
        var mapped = Claim(backend, Setting("PRINCIPAL_CLAIM"));
        if (Claim(backend, "oid") != user || Claim(backend, "tid") != tenant ||
            Claim(backend, "aud") != Setting("BACKEND_APP_ID") || string.IsNullOrWhiteSpace(mapped) ||
            !Claim(backend, "scp").Split(' ').Contains(Setting("BACKEND_SCOPE_NAME")) || exchanged.Token == token)
            throw new Failure(502, "Backend identity validation failed.");
        return new(exchanged.Token, mapped);
    }
    static string Node(string id) => Regex.IsMatch(id, @"\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z")
        ? id : throw new Failure(400, "Document UUID required.");
    static string Origin => Setting("ALFRESCO_BASE_URL").TrimEnd('/');
    static async Task<HttpResponseMessage> Send(Caller caller, string path, CancellationToken cancellation, string? body = null) {
        using var request = new HttpRequestMessage(body is null ? HttpMethod.Get : HttpMethod.Post, Origin + path);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", caller.Token);
        if (body is not null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
        var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellation);
        if (!response.IsSuccessStatusCode) {
            var status = (int)response.StatusCode;
            response.Dispose();
            throw new Failure(status is 401 or 403 or 404 ? status : 502, "Document unavailable or backend request rejected.");
        }
        return response;
    }
    static async Task<byte[]> Bounded(HttpResponseMessage response, int limit, CancellationToken cancellation) {
        if (response.Content.Headers.ContentLength > limit) throw new Failure(413, "Response exceeds byte limit.");
        await using var stream = await response.Content.ReadAsStreamAsync(cancellation);
        using var output = new MemoryStream();
        var buffer = new byte[8192];
        int count;
        while ((count = await stream.ReadAsync(buffer, cancellation)) > 0) {
            if (output.Length + count > limit) throw new Failure(413, "Response exceeds byte limit.");
            output.Write(buffer, 0, count);
        }
        return output.ToArray();
    }
    static async Task<JsonElement> Json(Caller caller, string path, CancellationToken cancellation, string? body = null) {
        using var response = await Send(caller, path, cancellation, body);
        using var document = JsonDocument.Parse(await Bounded(response, 262144, cancellation));
        return document.RootElement.Clone();
    }
    async Task<string> Run(ToolInvocationContext context, Func<Caller, CancellationToken, Task<object>> action) {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        try { return JsonSerializer.Serialize(await action(await Authenticate(context, timeout.Token), timeout.Token)); }
        catch (Failure ex) {
            logger.LogWarning("MCP request rejected with status {Status}.", ex.Status);
            return JsonSerializer.Serialize(new { statusCode = ex.Status, error = ex.Message });
        }
        catch (Exception ex) {
            logger.LogError("MCP request failed with exception type {Type}.", ex.GetType().Name);
            return JsonSerializer.Serialize(new { statusCode = 502, error = "Tool execution failed." });
        }
    }
    [Function("identity")]
    public Task<string> IdentityTool([McpToolTrigger("identity", "Confirm mapped repository identity and administrator status.")] ToolInvocationContext context) =>
        Run(context, async (caller, ct) => {
            var entry = (await Json(caller, $"{Core}/people/-me-", ct)).GetProperty("entry");
            return new {
                matchesAuthenticatedUser = string.Equals(entry.GetProperty("id").GetString(), caller.Principal, StringComparison.OrdinalIgnoreCase),
                isAdmin = entry.GetProperty("capabilities").GetProperty("isAdmin").GetBoolean()
            };
        });
    [Function("search")]
    public Task<string> Search([McpToolTrigger("search", "Literal keywords, 1-80 characters; up to five authorized documents.")] ToolInvocationContext context,
        [McpToolProperty("query", "Literal keywords.", isRequired: true)] string query) =>
        Run(context, async (caller, ct) => {
            if (string.IsNullOrWhiteSpace(query) || !Regex.IsMatch(query, @"\A[\p{L}\p{N} -]{1,80}\z"))
                throw new Failure(400, "Literal keywords required.");
            var body = JsonSerializer.Serialize(new {
                query = new { language = "afts", query = $"TYPE:\"cm:content\" AND TEXT:\"{query.Trim()}\"" },
                paging = new { maxItems = 5, skipCount = 0 }, include = new[] { "properties" }, fields = new[] { "id", "name", "properties" }
            });
            var result = await Json(caller, "/api/-default-/public/search/versions/1/search", ct, body);
            var list = result.GetProperty("list");
            return new {
                results = list.GetProperty("entries").EnumerateArray().Select(item => {
                    var entry = item.GetProperty("entry");
                    var title = entry.TryGetProperty("properties", out var properties) && properties.TryGetProperty("cm:title", out var t) ? t : entry.GetProperty("name");
                    return new { id = entry.GetProperty("id").GetString(), title = title.GetString() };
                }).ToArray(),
                hasMore = list.GetProperty("pagination").GetProperty("hasMoreItems").GetBoolean()
            };
        });
    [Function("fetch")]
    public Task<string> Fetch([McpToolTrigger("fetch", "Read original text/plain document, maximum 64 KiB.")] ToolInvocationContext context,
        [McpToolProperty("id", "Document UUID.", isRequired: true)] string id) =>
        Run(context, async (caller, ct) => {
            var entry = (await Json(caller, $"{Core}/nodes/{Node(id)}?include=properties", ct)).GetProperty("entry");
            if (!entry.TryGetProperty("content", out var content) || content.GetProperty("mimeType").GetString() != "text/plain")
                throw new Failure(415, "Plain text required.");
            if (content.GetProperty("sizeInBytes").GetInt64() > 65536) throw new Failure(413, "Response exceeds byte limit.");
            var source = $"{Core}/nodes/{Node(id)}/content";
            using var response = await Send(caller, source, ct);
            if (response.Content.Headers.ContentType?.MediaType != "text/plain") throw new Failure(415, "Plain text required.");
            var bytes = await Bounded(response, 65536, ct);
            return new { id, title = entry.GetProperty("name").GetString(), content = Encoding.UTF8.GetString(bytes), sourceUrl = Origin + source };
        });
}
