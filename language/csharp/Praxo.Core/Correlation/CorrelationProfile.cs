using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    public const string SpecVersion = "0.5.0";
    public const string ProfileName = "execution-correlation";
    public const string PropagationVersion = "0.5.0";
    public const string PropagationKind = "praxo/correlation";
    public const string McpMetaKey = "praxo.correlation/0.5.0";
    public const string ErrorCodeInvalid = "AGENT_CORRELATION_INVALID";
    public const string ErrorCodeConflict = "AGENT_CORRELATION_CONFLICT";
    public const int MaxSnapshotBytes = 4096;
    public const int MaxEnvelopeBytes = 4096;
    public const int MaxPropagationLinks = 16;
    public const int MaxDomainRefs = 32;
    public const int MaxCausalLinks = 16;
    public const int MaxRefIdLength = 256;
    public const int MaxRefSourceLength = 64;
    public const int MaxRefTypeLength = 64;
    public const int MaxRefVersionLength = 64;
    public const int MaxTraceStateBytes = 512;
    public const int MaxTraceStateMembers = 32;
    public const int MaxBaggageMembers = 4;
    public const int MaxBaggageBytes = 1024;
    public const int MaxPropagationCausalLinks = 8;
    public const int MaxWorkerEnvelopeDomainRefs = 8;
    public const int MaxIdLength = 128;
    public const int MaxSessionIdLength = 128;

    private static readonly HashSet<string> RefTypes = new(StringComparer.Ordinal)
    {
        "scope", "correlation", "session", "process", "checkpoint", "run", "event",
        "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
        "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
        "operation", "twin", "assertion", "snapshot", "sandbox", "external",
    };

    private static readonly Dictionary<string, string[]> CausalEdges = new(StringComparer.Ordinal)
    {
        ["triggered-by"] = ["event", "operation", "process"],
        ["retry-of"] = ["run", "operation"],
        ["resume-of"] = ["run", "checkpoint"],
        ["compensates"] = ["effect", "operation"],
        ["authorized-by"] = ["policyDecision"],
        ["approved-by"] = ["approval"],
        ["human-decided-by"] = ["humanDecision"],
        ["evaluated-by"] = ["policyEvaluation"],
        ["observes"] = ["effect", "receipt", "assertion"],
        ["links-run"] = ["run"],
    };

    private static readonly string[] SnapshotFields =
    [
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
        "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
        "domainRefs", "causalLinks",
    ];

    private static readonly string[] StringFields =
        ["runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId"];

    private static readonly Dictionary<string, string[]> RefFields = new(StringComparer.Ordinal)
    {
        ["scopeRef"] = ["scope"],
        ["correlationRef"] = ["correlation"],
        ["sessionRef"] = ["session"],
        ["processRef"] = ["process"],
        ["checkpointRef"] = ["checkpoint"],
    };

    private static readonly HashSet<string> RefAllowedKeys = new(StringComparer.Ordinal)
    {
        "source", "type", "id", "version", "verified",
    };

    internal static CorrelationException Invalid(string detail)
        => new(ErrorCodeInvalid, detail);

    internal static CorrelationException Conflict(string detail)
        => new(ErrorCodeConflict, detail);

    private static bool Match(string value, string pattern)
        => Regex.IsMatch(value, pattern, RegexOptions.CultureInvariant);

    internal static string ValidateSessionId(string? value)
    {
        if (string.IsNullOrEmpty(value) || value != value.Trim()
            || CorrelationJson.TextLength(value) > MaxSessionIdLength
            || CorrelationJson.HasControl(value))
        {
            throw Invalid("sessionId invalid");
        }
        return value;
    }

    public static string ValidateId(string? value)
    {
        if (string.IsNullOrEmpty(value) || value != value.Trim())
        {
            throw Invalid("id must be a non-empty trimmed string");
        }
        if (CorrelationJson.TextLength(value) > MaxIdLength
            || CorrelationJson.HasControl(value)
            || !Match(value, @"^[A-Za-z0-9._:-]{1,128}\z"))
        {
            throw Invalid("id format rejected");
        }
        return value;
    }

    public static CorrelationRef ValidateRef(
        CorrelationRef? reference,
        IEnumerable<string>? allowedTypes = null,
        bool untrusted = false)
    {
        if (reference == null)
        {
            throw Invalid("ref must be an object");
        }
        return ValidateRefJson(reference.ToJson(), allowedTypes, untrusted);
    }

    public static CorrelationRef ValidateRefJson(
        JsonObject? value,
        IEnumerable<string>? allowedTypes = null,
        bool untrusted = false)
    {
        if (value == null)
        {
            throw Invalid("ref must be an object");
        }
        foreach (var key in value.Select(item => item.Key))
        {
            if (!RefAllowedKeys.Contains(key))
            {
                throw Invalid("ref contains unknown fields");
            }
        }
        if (!value.TryGetPropertyValue("source", out var sourceNode)
            || !CorrelationJson.IsString(sourceNode, out var source)
            || !Match(source, @"^[a-z0-9][a-z0-9._-]{0,63}\z"))
        {
            throw Invalid("ref source invalid");
        }
        if (!value.TryGetPropertyValue("type", out var typeNode)
            || !CorrelationJson.IsString(typeNode, out var type)
            || !RefTypes.Contains(type)
            || !Match(type, @"^[a-z][a-zA-Z0-9]{0,63}\z"))
        {
            throw Invalid("ref type not in frozen enum");
        }
        if (allowedTypes != null && !allowedTypes.Contains(type, StringComparer.Ordinal))
        {
            throw Invalid("ref type not allowed for this field or edge");
        }
        if (!value.TryGetPropertyValue("id", out var idNode)
            || !CorrelationJson.IsString(idNode, out var id)
            || string.IsNullOrEmpty(id) || id != id.Trim()
            || CorrelationJson.TextLength(id) > MaxRefIdLength
            || CorrelationJson.HasControl(id))
        {
            throw Invalid("ref id invalid");
        }
        string? version = null;
        if (value.TryGetPropertyValue("version", out var versionNode))
        {
            if (!CorrelationJson.IsString(versionNode, out var text)
                || string.IsNullOrEmpty(text)
                || CorrelationJson.TextLength(text) > MaxRefVersionLength
                || CorrelationJson.HasControl(text))
            {
                throw Invalid("ref version invalid");
            }
            version = text;
        }
        var verified = false;
        if (value.TryGetPropertyValue("verified", out var verifiedNode))
        {
            if (!CorrelationJson.IsBool(verifiedNode, out verified))
            {
                throw Invalid("ref verified must be a boolean");
            }
        }
        return new CorrelationRef(source, type, id, version, untrusted ? false : verified);
    }

    public static CausalLink ValidateLink(CausalLink? link, bool untrusted = false)
    {
        if (link == null || link.Target == null)
        {
            throw Invalid("causal link must have exactly type and target");
        }
        return ValidateLinkJson(link.ToJson(), untrusted);
    }

    public static CausalLink ValidateLinkJson(JsonObject? value, bool untrusted = false)
    {
        if (value == null || value.Count != 2
            || !value.ContainsKey("type") || !value.ContainsKey("target"))
        {
            throw Invalid("causal link must have exactly type and target");
        }
        var typeNode = value["type"];
        if (!CorrelationJson.IsString(typeNode, out var type) || !CausalEdges.TryGetValue(type, out var allowed))
        {
            throw Invalid("causal edge type not in frozen enum");
        }
        if (value["target"] is not JsonObject targetNode)
        {
            throw Invalid("ref must be an object");
        }
        var target = ValidateRefJson(targetNode, allowed, untrusted);
        return new CausalLink(type, target);
    }

    public static CorrelationSnapshot ValidateSnapshot(CorrelationSnapshot? snapshot, bool untrusted = false)
    {
        if (snapshot == null)
        {
            throw Invalid("snapshot must be an object");
        }
        return ValidateSnapshotJson(snapshot.ToJson(), untrusted);
    }

    public static CorrelationSnapshot ValidateSnapshotJson(JsonObject? value, bool untrusted = false)
    {
        if (value == null)
        {
            throw Invalid("snapshot must be an object");
        }
        foreach (var key in value.Select(item => item.Key))
        {
            if (!SnapshotFields.Contains(key, StringComparer.Ordinal))
            {
                throw Invalid("snapshot contains unknown fields");
            }
        }
        var fields = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var key in StringFields)
        {
            if (!value.TryGetPropertyValue(key, out var item))
            {
                continue;
            }
            if (!CorrelationJson.IsString(item, out var text))
            {
                throw Invalid(key == "sessionId" ? "sessionId invalid" : "id must be a non-empty trimmed string");
            }
            fields[key] = key == "sessionId" ? ValidateSessionId(text) : ValidateId(text);
        }
        if (fields.TryGetValue("runId", out var runId)
            && fields.TryGetValue("parentRunId", out var parentRunId)
            && runId == parentRunId)
        {
            throw Invalid("run cannot be its own parent");
        }
        var refs = new Dictionary<string, CorrelationRef>(StringComparer.Ordinal);
        foreach (var (key, allowed) in RefFields)
        {
            if (!value.TryGetPropertyValue(key, out var item))
            {
                continue;
            }
            if (item == null)
            {
                throw Invalid($"{key} must be omitted when absent, not null");
            }
            if (item is not JsonObject refObject)
            {
                throw Invalid("ref must be an object");
            }
            refs[key] = ValidateRefJson(refObject, allowed, untrusted);
        }
        List<CorrelationRef>? domainRefs = null;
        if (value.TryGetPropertyValue("domainRefs", out var rawDomainRefs))
        {
            if (rawDomainRefs is not JsonArray items || items.Count > MaxDomainRefs)
            {
                throw Invalid("domainRefs exceeds limit");
            }
            var merged = new Dictionary<(string, string, string, string), CorrelationRef>();
            var order = new List<(string, string, string, string)>();
            foreach (var item in items)
            {
                if (item is not JsonObject refObject)
                {
                    throw Invalid("ref must be an object");
                }
                var validated = ValidateRefJson(refObject, null, untrusted);
                var key = (validated.Source, validated.Type, validated.Id, validated.Version ?? "");
                if (merged.ContainsKey(key))
                {
                    continue;
                }
                merged[key] = validated;
                order.Add(key);
            }
            if (order.Count > 0)
            {
                domainRefs = order.Select(key => merged[key]).ToList();
            }
        }
        List<CausalLink>? causalLinks = null;
        if (value.TryGetPropertyValue("causalLinks", out var rawLinks))
        {
            if (rawLinks is not JsonArray items || items.Count > MaxCausalLinks)
            {
                throw Invalid("causalLinks exceeds limit");
            }
            var merged = new Dictionary<(string, string, string, string, string), CausalLink>();
            var order = new List<(string, string, string, string, string)>();
            foreach (var item in items)
            {
                if (item is not JsonObject linkObject)
                {
                    throw Invalid("causal link must have exactly type and target");
                }
                var validated = ValidateLinkJson(linkObject, untrusted);
                var key = (validated.Type, validated.Target.Source, validated.Target.Type,
                    validated.Target.Id, validated.Target.Version ?? "");
                if (merged.ContainsKey(key))
                {
                    continue;
                }
                merged[key] = validated;
                order.Add(key);
            }
            if (order.Count > 0)
            {
                causalLinks = order.Select(key => merged[key]).ToList();
            }
        }
        var result = new CorrelationSnapshot
        {
            RunId = fields.GetValueOrDefault("runId", ""),
            RootRunId = fields.GetValueOrDefault("rootRunId", ""),
            ParentRunId = fields.GetValueOrDefault("parentRunId", ""),
            ActionId = fields.GetValueOrDefault("actionId", ""),
            AttemptId = fields.GetValueOrDefault("attemptId", ""),
            SessionId = fields.GetValueOrDefault("sessionId", ""),
            ScopeRef = refs.GetValueOrDefault("scopeRef"),
            CorrelationRef = refs.GetValueOrDefault("correlationRef"),
            SessionRef = refs.GetValueOrDefault("sessionRef"),
            ProcessRef = refs.GetValueOrDefault("processRef"),
            CheckpointRef = refs.GetValueOrDefault("checkpointRef"),
            DomainRefs = domainRefs,
            CausalLinks = causalLinks,
        };
        if (CorrelationJson.ByteLength(result.ToJson()) > MaxSnapshotBytes)
        {
            throw Invalid("snapshot exceeds byte budget");
        }
        return result;
    }

    public static CorrelationRef ProjectRef(CorrelationRef? reference)
    {
        if (reference == null)
        {
            throw Invalid("ref must be an object");
        }
        return new CorrelationRef(reference.Source, reference.Type, reference.Id, reference.Version, false);
    }

    public static CorrelationProjection Project(
        CorrelationSnapshot snapshot,
        bool includeScopeRef = false,
        bool includeDomainRefs = false)
    {
        var validated = ValidateSnapshot(snapshot);
        return new CorrelationProjection
        {
            SpecVersion = SpecVersion,
            RunId = validated.RunId,
            RootRunId = validated.RootRunId,
            ParentRunId = validated.ParentRunId,
            ActionId = validated.ActionId,
            AttemptId = validated.AttemptId,
            SessionId = validated.SessionId,
            ScopeRef = includeScopeRef ? ProjectRefOrNull(validated.ScopeRef) : null,
            CorrelationRef = ProjectRefOrNull(validated.CorrelationRef),
            SessionRef = ProjectRefOrNull(validated.SessionRef),
            ProcessRef = ProjectRefOrNull(validated.ProcessRef),
            CheckpointRef = ProjectRefOrNull(validated.CheckpointRef),
            DomainRefs = includeDomainRefs && validated.DomainRefs is { Count: > 0 }
                ? validated.DomainRefs.Select(ProjectRef).ToList()
                : null,
            CausalLinks = validated.CausalLinks is { Count: > 0 }
                ? validated.CausalLinks.Select(link => new CausalLink(link.Type, ProjectRef(link.Target))).ToList()
                : null,
        };
    }

    private static CorrelationRef? ProjectRefOrNull(CorrelationRef? reference)
        => reference == null ? null : ProjectRef(reference);
}
