using Microsoft.AspNetCore.Http;

namespace IndustrialMaintenance.Domain;

public sealed class IdentityDirectory
{
    private readonly Dictionary<string, Identity> _tokens;

    public IdentityDirectory()
    {
        DefaultAnalyst = new Identity("analyst-1", "acme", "analyst");
        DefaultReviewer = new Identity("reviewer-1", "acme", "reviewer");
        DefaultOther = new Identity("other-1", "other", "reviewer");
        _tokens = new Dictionary<string, Identity>(StringComparer.Ordinal)
        {
            [Environment.GetEnvironmentVariable("INDUSTRIAL_ANALYST_TOKEN") ?? "demo-analyst"] = DefaultAnalyst,
            [Environment.GetEnvironmentVariable("INDUSTRIAL_REVIEWER_TOKEN") ?? "demo-reviewer"] = DefaultReviewer,
            [Environment.GetEnvironmentVariable("INDUSTRIAL_OTHER_TOKEN") ?? "demo-other"] = DefaultOther,
        };
    }

    public Identity DefaultAnalyst { get; }

    public Identity DefaultReviewer { get; }

    public Identity DefaultOther { get; }

    public bool TryResolve(HttpContext context, out Identity identity, out IResult failure)
    {
        var header = context.Request.Headers.Authorization.ToString();
        if (!header.StartsWith("Bearer ", StringComparison.Ordinal) ||
            !_tokens.TryGetValue(header["Bearer ".Length..], out identity!))
        {
            identity = DefaultAnalyst;
            failure = Results.Json(
                new { error = "UNAUTHORIZED", message = "bearer token required" },
                statusCode: StatusCodes.Status401Unauthorized);
            return false;
        }
        failure = Results.Empty;
        return true;
    }
}
