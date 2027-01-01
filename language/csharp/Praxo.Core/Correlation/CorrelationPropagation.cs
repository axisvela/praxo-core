using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    private static readonly Regex TraceParentRegex = new(
        @"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})\z",
        RegexOptions.CultureInvariant);
    private static readonly Regex TraceStateKeyRegex = new(
        @"^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})\z",
        RegexOptions.CultureInvariant);
    private static readonly Regex TraceStateValueRegex = new(
        @"^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+\z",
        RegexOptions.CultureInvariant);

    private static bool ZeroHex(string value)
    {
        foreach (var ch in value)
        {
            if (ch != '0')
            {
                return false;
            }
        }
        return true;
    }

    public static TraceParent ValidateTraceParent(string? value)
    {
        if (value == null || value.Length > 55)
        {
            throw Invalid("traceparent must be a string of at most 55 characters");
        }
        var match = TraceParentRegex.Match(value);
        if (!match.Success)
        {
            throw Invalid("traceparent must be strict lowercase version 00");
        }
        var traceId = match.Groups[1].Value;
        var spanId = match.Groups[2].Value;
        var flags = match.Groups[3].Value;
        if (ZeroHex(traceId))
        {
            throw Invalid("traceparent trace-id must not be all zero");
        }
        if (ZeroHex(spanId))
        {
            throw Invalid("traceparent parent-id must not be all zero");
        }
        var flagValue = int.Parse(flags, NumberStyles.HexNumber, CultureInfo.InvariantCulture);
        return new TraceParent
        {
            Version = "00",
            TraceId = traceId,
            SpanId = spanId,
            Flags = flags,
            Sampled = (flagValue & 1) != 0,
        };
    }

    public static string FormatTraceParent(string? traceId, string? spanId, string? flags = "01")
    {
        if (traceId == null || !Regex.IsMatch(traceId, @"^[0-9a-f]{32}\z", RegexOptions.CultureInvariant))
        {
            throw Invalid("trace-id must be 32 lowercase hex characters");
        }
        if (ZeroHex(traceId))
        {
            throw Invalid("trace-id must not be all zero");
        }
        if (spanId == null || !Regex.IsMatch(spanId, @"^[0-9a-f]{16}\z", RegexOptions.CultureInvariant))
        {
            throw Invalid("span-id must be 16 lowercase hex characters");
        }
        if (ZeroHex(spanId))
        {
            throw Invalid("span-id must not be all zero");
        }
        if (flags == null || !Regex.IsMatch(flags, @"^[0-9a-f]{2}\z", RegexOptions.CultureInvariant))
        {
            throw Invalid("trace flags must be 2 lowercase hex characters");
        }
        var value = $"00-{traceId}-{spanId}-{flags}";
        ValidateTraceParent(value);
        return value;
    }

    public static List<TraceStateMember> ValidateTraceState(string? value)
    {
        if (value == null)
        {
            return new List<TraceStateMember>();
        }
        if (CorrelationJson.HasControl(value))
        {
            throw Invalid("tracestate contains control characters");
        }
        if (CorrelationJson.ByteLength(value) > MaxTraceStateBytes)
        {
            throw Invalid("tracestate exceeds byte limit");
        }
        if (string.IsNullOrWhiteSpace(value))
        {
            throw Invalid("tracestate must not be empty when present");
        }
        var members = value.Split(',');
        if (members.Length > MaxTraceStateMembers)
        {
            throw Invalid("tracestate exceeds member limit");
        }
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var parsed = new List<TraceStateMember>();
        foreach (var member in members)
        {
            var text = member.Trim();
            var index = text.IndexOf('=');
            if (index < 0)
            {
                throw Invalid("tracestate member missing '='");
            }
            var key = text[..index];
            var val = text[(index + 1)..];
            if (!TraceStateKeyRegex.IsMatch(key))
            {
                throw Invalid("tracestate key invalid");
            }
            if (!seen.Add(key))
            {
                throw Invalid("duplicate tracestate key");
            }
            if (val.Length == 0 || !TraceStateValueRegex.IsMatch(val)
                || val.StartsWith(" ", StringComparison.Ordinal)
                || val.EndsWith(" ", StringComparison.Ordinal))
            {
                throw Invalid("tracestate value invalid");
            }
            parsed.Add(new TraceStateMember { Key = key, Value = val });
        }
        return parsed;
    }

    public static string FormatTraceState(IEnumerable<TraceStateMember>? members)
    {
        var list = members?.ToList() ?? new List<TraceStateMember>();
        if (list.Count == 0)
        {
            return "";
        }
        var value = string.Join(",", list.Select(item => item.Key + "=" + item.Value));
        ValidateTraceState(value);
        return value;
    }

    public static Dictionary<string, string> EncodeObservation(
        string? traceId = null,
        string? spanId = null,
        string? flags = "01",
        string? tracestate = null,
        string? traceparent = null)
    {
        if (traceparent != null)
        {
            var parsed = ValidateTraceParent(traceparent);
            if (traceId != null || spanId != null)
            {
                throw Invalid("provide traceparent or trace_id/span_id, not both");
            }
            traceId = parsed.TraceId;
            spanId = parsed.SpanId;
            flags = parsed.Flags;
        }
        var formatted = FormatTraceParent(traceId, spanId, flags);
        var headers = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["traceparent"] = formatted,
        };
        if (tracestate != null)
        {
            var parsedState = ValidateTraceState(tracestate);
            if (parsedState.Count > 0)
            {
                headers["tracestate"] = FormatTraceState(parsedState);
            }
        }
        return headers;
    }

    public static Dictionary<string, string> EncodeObservationFromTraceParent(
        string? traceparent,
        string? tracestate = null)
    {
        if (traceparent == null)
        {
            throw Invalid("traceparent must be a string of at most 55 characters");
        }
        return EncodeObservation(tracestate: tracestate, traceparent: traceparent);
    }

    public static CorrelationObservation DecodeObservation(IDictionary<string, string>? headers)
    {
        if (headers == null)
        {
            throw Invalid("headers must be an object");
        }
        var lowered = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in headers)
        {
            if (pair.Key == null || pair.Value == null)
            {
                throw Invalid("header names and values must be strings");
            }
            if (CorrelationJson.HasControl(pair.Value))
            {
                throw Invalid("header value contains control characters");
            }
            lowered[pair.Key.ToLowerInvariant()] = pair.Value;
        }
        if (!lowered.TryGetValue("traceparent", out var rawTraceParent))
        {
            throw Invalid("traceparent header is required");
        }
        var parsed = ValidateTraceParent(rawTraceParent);
        string? normalizedState = null;
        if (lowered.TryGetValue("tracestate", out var rawTraceState))
        {
            var parsedState = ValidateTraceState(rawTraceState);
            var normalized = FormatTraceState(parsedState);
            normalizedState = normalized.Length == 0 ? null : normalized;
        }
        return new CorrelationObservation
        {
            TraceId = parsed.TraceId,
            SpanId = parsed.SpanId,
            Flags = parsed.Flags,
            Sampled = parsed.Sampled,
            TraceState = normalizedState,
        };
    }

    public static CorrelationEnvelope EncodeEnvelope(CorrelationSnapshot? snapshot)
    {
        var validated = ValidateSnapshot(snapshot);
        if (string.IsNullOrEmpty(validated.RunId) || string.IsNullOrEmpty(validated.RootRunId))
        {
            throw Invalid("propagated snapshot requires runId and rootRunId");
        }
        if (validated.DomainRefs is { Count: > MaxWorkerEnvelopeDomainRefs })
        {
            throw Invalid("domainRefs exceeds propagation limit");
        }
        if (validated.CausalLinks is { Count: > MaxPropagationCausalLinks })
        {
            throw Invalid("causalLinks exceeds propagation limit");
        }
        var envelope = new CorrelationEnvelope
        {
            Kind = PropagationKind,
            Version = PropagationVersion,
            RunId = validated.RunId,
            RootRunId = validated.RootRunId,
            SessionId = validated.SessionId,
            CorrelationRef = validated.CorrelationRef == null ? null : ProjectRef(validated.CorrelationRef),
            SessionRef = validated.SessionRef == null ? null : ProjectRef(validated.SessionRef),
            ProcessRef = validated.ProcessRef == null ? null : ProjectRef(validated.ProcessRef),
            CheckpointRef = validated.CheckpointRef == null ? null : ProjectRef(validated.CheckpointRef),
            DomainRefs = validated.DomainRefs?.Select(ProjectRef).ToList(),
            CausalLinks = validated.CausalLinks
                ?.Select(link => new CausalLink(link.Type, ProjectRef(link.Target)))
                .ToList(),
        };
        if (CorrelationJson.ByteLength(envelope.ToJson()) > MaxEnvelopeBytes)
        {
            throw Invalid("envelope exceeds byte budget");
        }
        return envelope;
    }

    public static CorrelationSnapshot DecodeEnvelope(JsonObject? value)
    {
        if (value == null)
        {
            throw Invalid("envelope must be an object");
        }
        var allowed = new HashSet<string>(StringComparer.Ordinal)
        {
            "kind", "version", "runId", "rootRunId", "sessionId",
            "correlationRef", "sessionRef", "processRef", "checkpointRef",
            "domainRefs", "causalLinks",
        };
        foreach (var key in value.Select(item => item.Key))
        {
            if (!allowed.Contains(key))
            {
                throw Invalid("envelope contains unknown fields");
            }
        }
        if (!value.TryGetPropertyValue("kind", out var kindNode)
            || !CorrelationJson.IsString(kindNode, out var kind)
            || kind != PropagationKind
            || !value.TryGetPropertyValue("version", out var versionNode)
            || !CorrelationJson.IsString(versionNode, out var version)
            || version != PropagationVersion)
        {
            throw Invalid("envelope kind or version mismatch");
        }
        if (CorrelationJson.ByteLength(value) > MaxEnvelopeBytes)
        {
            throw Invalid("envelope exceeds byte budget");
        }
        var snapshot = new JsonObject();
        foreach (var key in new[] { "runId", "rootRunId", "sessionId" })
        {
            if (value.TryGetPropertyValue(key, out var item))
            {
                snapshot[key] = item?.DeepClone();
            }
        }
        if (!snapshot.ContainsKey("runId") || !snapshot.ContainsKey("rootRunId"))
        {
            throw Invalid("envelope requires runId and rootRunId");
        }
        foreach (var key in new[] { "correlationRef", "sessionRef", "processRef", "checkpointRef" })
        {
            if (!value.TryGetPropertyValue(key, out var item))
            {
                continue;
            }
            if (item is not JsonObject refObject)
            {
                throw Invalid("ref must be an object");
            }
            snapshot[key] = refObject.DeepClone();
        }
        if (value.TryGetPropertyValue("domainRefs", out var domainRefs))
        {
            if (domainRefs is not JsonArray items || items.Count > MaxWorkerEnvelopeDomainRefs)
            {
                throw Invalid("envelope domainRefs exceeds propagation limit");
            }
            snapshot["domainRefs"] = items.DeepClone();
        }
        if (value.TryGetPropertyValue("causalLinks", out var causalLinks))
        {
            if (causalLinks is not JsonArray items || items.Count > MaxPropagationCausalLinks)
            {
                throw Invalid("envelope causalLinks exceeds propagation limit");
            }
            snapshot["causalLinks"] = items.DeepClone();
        }
        return ValidateSnapshotJson(snapshot, untrusted: true);
    }

    public static string EncodeWorker(CorrelationSnapshot? snapshot)
    {
        var envelope = EncodeEnvelope(snapshot);
        var encoded = CorrelationJson.CanonicalObject(envelope.ToJson());
        if (CorrelationJson.ByteLength(encoded) > MaxEnvelopeBytes)
        {
            throw Invalid("worker envelope exceeds byte budget");
        }
        return encoded;
    }

    public static CorrelationSnapshot DecodeWorker(string? payload)
    {
        if (payload == null)
        {
            throw Invalid("worker payload must be a JSON string");
        }
        if (CorrelationJson.ByteLength(payload) > MaxEnvelopeBytes)
        {
            throw Invalid("worker envelope exceeds byte budget");
        }
        var data = CorrelationJson.ParseStrictObject(payload);
        return DecodeEnvelope(data);
    }

    public static JsonObject EncodeMcpMeta(CorrelationSnapshot? snapshot)
    {
        var envelope = EncodeEnvelope(snapshot);
        return new JsonObject
        {
            [McpMetaKey] = envelope.ToJson(),
        };
    }

    public static CorrelationSnapshot DecodeMcpMeta(JsonObject? meta)
    {
        if (meta == null)
        {
            throw Invalid("MCP _meta must be an object");
        }
        if (!meta.TryGetPropertyValue(McpMetaKey, out var entry))
        {
            throw Invalid("MCP _meta missing correlation entry");
        }
        if (entry is not JsonObject envelope)
        {
            throw Invalid("envelope must be an object");
        }
        return DecodeEnvelope(envelope);
    }

    public static CorrelationSnapshot AdoptContext(
        CorrelationSnapshot? incoming,
        string? localRunId,
        string? sessionId = null,
        CorrelationRef? hostScopeRef = null)
    {
        var validatedIncoming = ValidateSnapshot(incoming, untrusted: true);
        if (string.IsNullOrEmpty(validatedIncoming.RunId))
        {
            throw Invalid("propagated context has no runId");
        }
        var runId = ValidateId(localRunId);
        if (runId == validatedIncoming.RunId)
        {
            throw Invalid("adopted runId must differ from propagated runId");
        }
        var result = new CorrelationSnapshot
        {
            RunId = runId,
            RootRunId = runId,
            SessionId = sessionId ?? validatedIncoming.SessionId,
            CorrelationRef = validatedIncoming.CorrelationRef == null
                ? null
                : ProjectRef(validatedIncoming.CorrelationRef),
            SessionRef = validatedIncoming.SessionRef == null
                ? null
                : ProjectRef(validatedIncoming.SessionRef),
            ProcessRef = validatedIncoming.ProcessRef == null
                ? null
                : ProjectRef(validatedIncoming.ProcessRef),
            CheckpointRef = validatedIncoming.CheckpointRef == null
                ? null
                : ProjectRef(validatedIncoming.CheckpointRef),
        };
        if (hostScopeRef != null)
        {
            result = WithScope(result, ValidateRef(hostScopeRef, ["scope"]));
        }
        List<CorrelationRef>? domainRefs = null;
        if (validatedIncoming.DomainRefs is { Count: > 0 })
        {
            domainRefs = validatedIncoming.DomainRefs
                .Take(MaxWorkerEnvelopeDomainRefs)
                .Select(ProjectRef)
                .ToList();
        }
        var links = validatedIncoming.CausalLinks?
            .Select(link => new CausalLink(link.Type, ProjectRef(link.Target)))
            .ToList() ?? new List<CausalLink>();
        var newLink = new CausalLink(
            "links-run",
            new CorrelationRef("praxo-core", "run", validatedIncoming.RunId, null, false));
        if (!links.Any(item => LinkKeyEquals(item, newLink)))
        {
            links.Add(newLink);
        }
        if (links.Count > MaxCausalLinks)
        {
            throw Invalid("adopted causalLinks exceed snapshot limit");
        }
        result = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            SessionId = result.SessionId,
            ScopeRef = result.ScopeRef,
            CorrelationRef = result.CorrelationRef,
            SessionRef = result.SessionRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = result.CheckpointRef,
            DomainRefs = domainRefs,
            CausalLinks = links,
        };
        return ValidateSnapshot(result);
    }

    public static CorrelationSnapshot AdoptWorkerContext(
        string? payload,
        string? localRunId,
        string? sessionId = null,
        CorrelationRef? hostScopeRef = null)
        => AdoptContext(DecodeWorker(payload), localRunId, sessionId, hostScopeRef);

    public static CorrelationSnapshot AdoptMcpContext(
        JsonObject? meta,
        string? localRunId,
        string? sessionId = null,
        CorrelationRef? hostScopeRef = null)
        => AdoptContext(DecodeMcpMeta(meta), localRunId, sessionId, hostScopeRef);
}
