using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public sealed class CorrelationException : PraxoException
{
    public CorrelationException(string code, string detail = "")
        : base(code, detail.Length == 0 ? code : detail)
    {
    }
}

public sealed class CorrelationRef
{
    public string Source { get; init; } = "";

    public string Type { get; init; } = "";

    public string Id { get; init; } = "";

    public string? Version { get; init; }

    public bool Verified { get; init; }

    public CorrelationRef()
    {
    }

    public CorrelationRef(string source, string type, string id, string? version = null, bool verified = false)
    {
        Source = source;
        Type = type;
        Id = id;
        Version = version;
        Verified = verified;
    }

    public JsonObject ToJson(bool includeVerified = true)
    {
        var result = new JsonObject
        {
            ["source"] = Source,
            ["type"] = Type,
            ["id"] = Id,
        };
        if (Version != null)
        {
            result["version"] = Version;
        }
        if (includeVerified)
        {
            result["verified"] = Verified;
        }
        return result;
    }

    public CorrelationRef Copy(bool? verified = null)
        => new(Source, Type, Id, Version, verified ?? Verified);
}

public sealed class CausalLink
{
    public string Type { get; init; } = "";

    public CorrelationRef Target { get; init; } = new();

    public CausalLink()
    {
    }

    public CausalLink(string type, CorrelationRef target)
    {
        Type = type;
        Target = target;
    }

    public JsonObject ToJson(bool includeVerified = true)
        => new()
        {
            ["type"] = Type,
            ["target"] = Target.ToJson(includeVerified),
        };
}

public sealed class CorrelationSnapshot
{
    public string RunId { get; init; } = "";

    public string RootRunId { get; init; } = "";

    public string ParentRunId { get; init; } = "";

    public string ActionId { get; init; } = "";

    public string AttemptId { get; init; } = "";

    public string SessionId { get; init; } = "";

    public CorrelationRef? ScopeRef { get; init; }

    public CorrelationRef? CorrelationRef { get; init; }

    public CorrelationRef? SessionRef { get; init; }

    public CorrelationRef? ProcessRef { get; init; }

    public CorrelationRef? CheckpointRef { get; init; }

    public List<CorrelationRef>? DomainRefs { get; init; }

    public List<CausalLink>? CausalLinks { get; init; }

    public JsonObject ToJson()
    {
        var result = new JsonObject();
        CorrelationJson.AddString(result, "runId", RunId);
        CorrelationJson.AddString(result, "rootRunId", RootRunId);
        CorrelationJson.AddString(result, "parentRunId", ParentRunId);
        CorrelationJson.AddString(result, "actionId", ActionId);
        CorrelationJson.AddString(result, "attemptId", AttemptId);
        CorrelationJson.AddString(result, "sessionId", SessionId);
        CorrelationJson.AddRef(result, "scopeRef", ScopeRef);
        CorrelationJson.AddRef(result, "correlationRef", CorrelationRef);
        CorrelationJson.AddRef(result, "sessionRef", SessionRef);
        CorrelationJson.AddRef(result, "processRef", ProcessRef);
        CorrelationJson.AddRef(result, "checkpointRef", CheckpointRef);
        if (DomainRefs is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in DomainRefs)
            {
                items.Add(item.ToJson());
            }
            result["domainRefs"] = items;
        }
        if (CausalLinks is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in CausalLinks)
            {
                items.Add(item.ToJson());
            }
            result["causalLinks"] = items;
        }
        return result;
    }

    public CorrelationSnapshot Copy()
        => new()
        {
            RunId = RunId,
            RootRunId = RootRunId,
            ParentRunId = ParentRunId,
            ActionId = ActionId,
            AttemptId = AttemptId,
            SessionId = SessionId,
            ScopeRef = ScopeRef?.Copy(),
            CorrelationRef = CorrelationRef?.Copy(),
            SessionRef = SessionRef?.Copy(),
            ProcessRef = ProcessRef?.Copy(),
            CheckpointRef = CheckpointRef?.Copy(),
            DomainRefs = DomainRefs?.Select(item => item.Copy()).ToList(),
            CausalLinks = CausalLinks?.Select(item => new CausalLink(item.Type, item.Target.Copy())).ToList(),
        };
}

public sealed class CorrelationProjection
{
    public string SpecVersion { get; init; } = CorrelationProfile.SpecVersion;

    public string RunId { get; init; } = "";

    public string RootRunId { get; init; } = "";

    public string ParentRunId { get; init; } = "";

    public string ActionId { get; init; } = "";

    public string AttemptId { get; init; } = "";

    public string SessionId { get; init; } = "";

    public CorrelationRef? ScopeRef { get; init; }

    public CorrelationRef? CorrelationRef { get; init; }

    public CorrelationRef? SessionRef { get; init; }

    public CorrelationRef? ProcessRef { get; init; }

    public CorrelationRef? CheckpointRef { get; init; }

    public List<CorrelationRef>? DomainRefs { get; init; }

    public List<CausalLink>? CausalLinks { get; init; }

    public JsonObject ToJson()
    {
        var result = new JsonObject
        {
            ["specVersion"] = SpecVersion,
        };
        CorrelationJson.AddString(result, "runId", RunId);
        CorrelationJson.AddString(result, "rootRunId", RootRunId);
        CorrelationJson.AddString(result, "parentRunId", ParentRunId);
        CorrelationJson.AddString(result, "actionId", ActionId);
        CorrelationJson.AddString(result, "attemptId", AttemptId);
        CorrelationJson.AddString(result, "sessionId", SessionId);
        CorrelationJson.AddRef(result, "scopeRef", ScopeRef, includeVerified: false);
        CorrelationJson.AddRef(result, "correlationRef", CorrelationRef, includeVerified: false);
        CorrelationJson.AddRef(result, "sessionRef", SessionRef, includeVerified: false);
        CorrelationJson.AddRef(result, "processRef", ProcessRef, includeVerified: false);
        CorrelationJson.AddRef(result, "checkpointRef", CheckpointRef, includeVerified: false);
        if (DomainRefs is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in DomainRefs)
            {
                items.Add(item.ToJson(includeVerified: false));
            }
            result["domainRefs"] = items;
        }
        if (CausalLinks is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in CausalLinks)
            {
                items.Add(item.ToJson(includeVerified: false));
            }
            result["causalLinks"] = items;
        }
        return result;
    }
}

public sealed class CorrelationHostContext
{
    public CorrelationRef? ScopeRef { get; init; }

    public CorrelationRef? CorrelationRef { get; init; }

    public CorrelationRef? SessionRef { get; init; }

    public CorrelationRef? ProcessRef { get; init; }
}

public sealed class CorrelationRetryInput
{
    public string EffectCertainty { get; init; } = "";

    public bool Idempotent { get; init; }

    public bool HasIdempotencyKey { get; init; }

    public bool Reconciled { get; init; }

    public bool EffectConfirmedAbsent { get; init; }
}

public sealed class CorrelationRetryDecision
{
    public bool AllowRetry { get; init; }

    public string Reason { get; init; } = "";

    public JsonObject ToJson()
        => new()
        {
            ["allowRetry"] = AllowRetry,
            ["reason"] = Reason,
        };
}

public sealed class TraceParent
{
    public string Version { get; init; } = "00";

    public string TraceId { get; init; } = "";

    public string SpanId { get; init; } = "";

    public string Flags { get; init; } = "";

    public bool Sampled { get; init; }

    public JsonObject ToJson()
        => new()
        {
            ["version"] = Version,
            ["traceId"] = TraceId,
            ["spanId"] = SpanId,
            ["flags"] = Flags,
            ["sampled"] = Sampled,
        };
}

public sealed class TraceStateMember
{
    public string Key { get; init; } = "";

    public string Value { get; init; } = "";

    public JsonObject ToJson()
        => new()
        {
            ["key"] = Key,
            ["value"] = Value,
        };
}

public sealed class CorrelationObservation
{
    public string TraceId { get; init; } = "";

    public string SpanId { get; init; } = "";

    public string Flags { get; init; } = "";

    public bool Sampled { get; init; }

    public string? TraceState { get; init; }

    public JsonObject ToJson()
        => new()
        {
            ["traceId"] = TraceId,
            ["spanId"] = SpanId,
            ["flags"] = Flags,
            ["sampled"] = Sampled,
            ["tracestate"] = TraceState,
        };
}

public sealed class CorrelationEnvelope
{
    public string Kind { get; init; } = "";

    public string Version { get; init; } = "";

    public string RunId { get; init; } = "";

    public string RootRunId { get; init; } = "";

    public string SessionId { get; init; } = "";

    public CorrelationRef? CorrelationRef { get; init; }

    public CorrelationRef? SessionRef { get; init; }

    public CorrelationRef? ProcessRef { get; init; }

    public CorrelationRef? CheckpointRef { get; init; }

    public List<CorrelationRef>? DomainRefs { get; init; }

    public List<CausalLink>? CausalLinks { get; init; }

    public JsonObject ToJson()
    {
        var result = new JsonObject
        {
            ["kind"] = Kind,
            ["version"] = Version,
            ["runId"] = RunId,
            ["rootRunId"] = RootRunId,
        };
        CorrelationJson.AddString(result, "sessionId", SessionId);
        CorrelationJson.AddRef(result, "correlationRef", CorrelationRef, includeVerified: false);
        CorrelationJson.AddRef(result, "sessionRef", SessionRef, includeVerified: false);
        CorrelationJson.AddRef(result, "processRef", ProcessRef, includeVerified: false);
        CorrelationJson.AddRef(result, "checkpointRef", CheckpointRef, includeVerified: false);
        if (DomainRefs is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in DomainRefs)
            {
                items.Add(item.ToJson(includeVerified: false));
            }
            result["domainRefs"] = items;
        }
        if (CausalLinks is { Count: > 0 })
        {
            var items = new JsonArray();
            foreach (var item in CausalLinks)
            {
                items.Add(item.ToJson(includeVerified: false));
            }
            result["causalLinks"] = items;
        }
        return result;
    }
}
