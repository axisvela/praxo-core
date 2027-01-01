using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    private static JsonObject RequireObject(JsonNode? input, string message)
    {
        if (input is JsonObject obj)
        {
            return obj;
        }
        throw Invalid(message);
    }

    private static bool OptionalBool(JsonObject data, string key)
    {
        if (!data.TryGetPropertyValue(key, out var node) || node == null)
        {
            return false;
        }
        if (!CorrelationJson.IsBool(node, out var value))
        {
            throw Invalid($"{key} must be boolean");
        }
        return value;
    }

    private static string? OptionalString(JsonObject data, string key)
    {
        if (!data.TryGetPropertyValue(key, out var node) || node == null)
        {
            return null;
        }
        if (!CorrelationJson.IsString(node, out var value))
        {
            throw Invalid($"{key} must be a string");
        }
        return value;
    }

    private static bool TryStringOrNull(JsonObject data, string key, string? defaultValue, out string? value)
    {
        if (!data.TryGetPropertyValue(key, out var node))
        {
            value = defaultValue;
            return true;
        }
        if (node == null)
        {
            value = null;
            return true;
        }
        if (!CorrelationJson.IsString(node, out var text))
        {
            value = null;
            return false;
        }
        value = text;
        return true;
    }

    private static CorrelationSnapshot ParseSnapshotNode(JsonNode? node, bool untrusted = false)
    {
        if (node is not JsonObject obj)
        {
            throw Invalid("snapshot must be an object");
        }
        return ValidateSnapshotJson(obj, untrusted);
    }

    private static JsonObject? ParseOptionalRefObject(JsonObject data, string key)
    {
        if (!data.TryGetPropertyValue(key, out var node) || node == null)
        {
            return null;
        }
        if (node is not JsonObject obj)
        {
            throw Invalid("ref must be an object");
        }
        return obj;
    }

    private static CorrelationHostContext ParseHostContext(JsonObject? hostNode)
    {
        if (hostNode == null)
        {
            return new CorrelationHostContext();
        }
        var allowed = new HashSet<string>(StringComparer.Ordinal)
        {
            "scopeRef", "correlationRef", "sessionRef", "processRef",
        };
        foreach (var key in hostNode.Select(item => item.Key))
        {
            if (!allowed.Contains(key))
            {
                throw Invalid("host context contains non-host keys");
            }
        }
        CorrelationRef? Parse(string key, string[] types)
        {
            if (!hostNode.TryGetPropertyValue(key, out var node) || node == null)
            {
                return null;
            }
            if (node is not JsonObject obj)
            {
                throw Invalid("ref must be an object");
            }
            return ValidateRefJson(obj, types);
        }
        return new CorrelationHostContext
        {
            ScopeRef = Parse("scopeRef", ["scope"]),
            CorrelationRef = Parse("correlationRef", ["correlation"]),
            SessionRef = Parse("sessionRef", ["session"]),
            ProcessRef = Parse("processRef", ["process"]),
        };
    }

    private static JsonArray TraceStateArray(IEnumerable<TraceStateMember> members)
    {
        var array = new JsonArray();
        foreach (var member in members)
        {
            array.Add(member.ToJson());
        }
        return array;
    }

    private static JsonObject HeadersJson(Dictionary<string, string> headers)
    {
        var result = new JsonObject();
        foreach (var pair in headers)
        {
            result[pair.Key] = pair.Value;
        }
        return result;
    }

    public static JsonNode? Execute(string operation, JsonNode? input)
    {
        if (operation == "validate")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshotNode = data.TryGetPropertyValue("snapshot", out var rawSnapshot) ? rawSnapshot : null;
            var untrusted = OptionalBool(data, "untrusted");
            return ParseSnapshotNode(snapshotNode, untrusted).ToJson();
        }
        if (operation == "start_run")
        {
            var data = RequireObject(input, "snapshot must be an object");
            CorrelationSnapshot? parent = null;
            if (data.TryGetPropertyValue("parent", out var parentNode) && parentNode != null)
            {
                parent = ParseSnapshotNode(parentNode);
            }
            var runId = OptionalString(data, "run_id");
            var sessionId = OptionalString(data, "session_id");
            CorrelationHostContext? host = null;
            if (data.TryGetPropertyValue("host", out var hostNode) && hostNode != null)
            {
                host = ParseHostContext(RequireObject(hostNode, "host context contains non-host keys"));
            }
            return StartRun(parent, runId, sessionId, host).ToJson();
        }
        if (operation == "start_action")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return StartAction(snapshot, OptionalString(data, "action_id")).ToJson();
        }
        if (operation == "start_attempt")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return StartAttempt(snapshot, OptionalString(data, "attempt_id")).ToJson();
        }
        if (operation == "authorize_retry")
        {
            var data = RequireObject(input, "retry input must be an object");
            return AuthorizeRetry(data).ToJson();
        }
        if (operation == "resume_run")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var previous = ParseSnapshotNode(data.TryGetPropertyValue("previous", out var node) ? node : null);
            CorrelationRef? checkpointRef = null;
            var checkpointNode = ParseOptionalRefObject(data, "checkpoint_ref");
            if (checkpointNode != null)
            {
                checkpointRef = ValidateRefJson(checkpointNode, ["checkpoint"]);
            }
            var relation = "resume-of";
            if (data.TryGetPropertyValue("relation", out var relationNode))
            {
                if (!CorrelationJson.IsString(relationNode, out var relationText))
                {
                    throw Invalid("resume relation must be resume-of or retry-of");
                }
                relation = relationText;
            }
            CorrelationRef? hostScopeRef = null;
            var scopeNode = ParseOptionalRefObject(data, "host_scope_ref");
            if (scopeNode != null)
            {
                hostScopeRef = ValidateRefJson(scopeNode, ["scope"]);
            }
            return ResumeRun(previous, OptionalString(data, "new_run_id"), checkpointRef, relation, hostScopeRef).ToJson();
        }
        if (operation == "add_causal_link")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            var untrusted = OptionalBool(data, "untrusted");
            var linkNode = data.TryGetPropertyValue("link", out var rawLink) ? rawLink : null;
            if (linkNode is not JsonObject linkObject)
            {
                throw Invalid("causal link must have exactly type and target");
            }
            var link = ValidateLinkJson(linkObject, untrusted);
            return AddCausalLink(snapshot, link, untrusted).ToJson();
        }
        if (operation == "add_domain_ref")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            var untrusted = OptionalBool(data, "untrusted");
            var refNode = data.TryGetPropertyValue("ref", out var rawRef) ? rawRef : null;
            if (refNode is not JsonObject refObject)
            {
                throw Invalid("ref must be an object");
            }
            var reference = ValidateRefJson(refObject, null, untrusted);
            return AddDomainRef(snapshot, reference, untrusted).ToJson();
        }
        if (operation == "resolve_context")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var untrustedExplicit = OptionalBool(data, "untrusted_explicit");
            CorrelationSnapshot? explicitSnapshot = null;
            if (data.TryGetPropertyValue("explicit", out var explicitNode) && explicitNode != null)
            {
                explicitSnapshot = ParseSnapshotNode(explicitNode, untrustedExplicit);
            }
            CorrelationSnapshot? ambient = null;
            if (data.TryGetPropertyValue("ambient", out var ambientNode) && ambientNode != null)
            {
                ambient = ParseSnapshotNode(ambientNode);
            }
            return ResolveContext(explicitSnapshot, ambient, untrustedExplicit).ToJson();
        }
        if (operation == "project")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return Project(
                snapshot,
                OptionalBool(data, "include_scope_ref"),
                OptionalBool(data, "include_domain_refs")).ToJson();
        }
        if (operation == "validate_traceparent")
        {
            if (input == null || !CorrelationJson.IsString(input, out var value))
            {
                throw Invalid("traceparent must be a string of at most 55 characters");
            }
            return ValidateTraceParent(value).ToJson();
        }
        if (operation == "format_traceparent")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var traceId = OptionalString(data, "trace_id");
            var spanId = OptionalString(data, "span_id");
            string? flags = "01";
            if (!TryStringOrNull(data, "flags", "01", out flags))
            {
                throw Invalid("trace flags must be 2 lowercase hex characters");
            }
            return JsonValue.Create(FormatTraceParent(traceId, spanId, flags));
        }
        if (operation == "validate_tracestate")
        {
            if (input == null)
            {
                return TraceStateArray(ValidateTraceState(null));
            }
            if (!CorrelationJson.IsString(input, out var value))
            {
                throw Invalid("tracestate must be a string");
            }
            return TraceStateArray(ValidateTraceState(value));
        }
        if (operation == "encode_observation")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var traceId = OptionalString(data, "trace_id");
            var spanId = OptionalString(data, "span_id");
            string? flags = "01";
            if (!TryStringOrNull(data, "flags", "01", out flags))
            {
                throw Invalid("trace flags must be 2 lowercase hex characters");
            }
            var tracestate = OptionalString(data, "tracestate");
            var traceparent = OptionalString(data, "traceparent");
            return HeadersJson(EncodeObservation(traceId, spanId, flags, tracestate, traceparent));
        }
        if (operation == "decode_observation")
        {
            var data = RequireObject(input, "headers must be an object");
            var headers = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var pair in data)
            {
                if (!CorrelationJson.IsString(pair.Value, out var headerValue))
                {
                    throw Invalid("header names and values must be strings");
                }
                headers[pair.Key] = headerValue;
            }
            return DecodeObservation(headers).ToJson();
        }
        if (operation == "encode_envelope")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return EncodeEnvelope(snapshot).ToJson();
        }
        if (operation == "decode_envelope")
        {
            var envelope = RequireObject(input, "envelope must be an object");
            return DecodeEnvelope(envelope).ToJson();
        }
        if (operation == "encode_worker")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return JsonValue.Create(EncodeWorker(snapshot));
        }
        if (operation == "decode_worker")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var payload = OptionalString(data, "payload");
            return DecodeWorker(payload).ToJson();
        }
        if (operation == "encode_mcp_meta")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var snapshot = ParseSnapshotNode(data.TryGetPropertyValue("snapshot", out var node) ? node : null);
            return EncodeMcpMeta(snapshot);
        }
        if (operation == "decode_mcp_meta")
        {
            var meta = RequireObject(input, "MCP _meta must be an object");
            return DecodeMcpMeta(meta).ToJson();
        }
        if (operation == "adopt_context")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var incomingNode = data.TryGetPropertyValue("incoming", out var rawIncoming) ? rawIncoming : null;
            var incoming = ParseSnapshotNode(incomingNode, untrusted: true);
            var localRunId = OptionalString(data, "local_run_id");
            var sessionId = OptionalString(data, "session_id");
            CorrelationRef? hostScopeRef = null;
            var scopeNode = ParseOptionalRefObject(data, "host_scope_ref");
            if (scopeNode != null)
            {
                hostScopeRef = ValidateRefJson(scopeNode, ["scope"]);
            }
            return AdoptContext(incoming, localRunId, sessionId, hostScopeRef).ToJson();
        }
        if (operation == "adopt_worker_context")
        {
            var data = RequireObject(input, "snapshot must be an object");
            var payload = OptionalString(data, "payload");
            var localRunId = OptionalString(data, "local_run_id");
            var sessionId = OptionalString(data, "session_id");
            CorrelationRef? hostScopeRef = null;
            var scopeNode = ParseOptionalRefObject(data, "host_scope_ref");
            if (scopeNode != null)
            {
                hostScopeRef = ValidateRefJson(scopeNode, ["scope"]);
            }
            return AdoptWorkerContext(payload, localRunId, sessionId, hostScopeRef).ToJson();
        }
        if (operation == "adopt_mcp_context")
        {
            var data = RequireObject(input, "snapshot must be an object");
            if (!data.TryGetPropertyValue("meta", out var metaNode) || metaNode is not JsonObject meta)
            {
                throw Invalid("MCP _meta must be an object");
            }
            var localRunId = OptionalString(data, "local_run_id");
            var sessionId = OptionalString(data, "session_id");
            CorrelationRef? hostScopeRef = null;
            var scopeNode = ParseOptionalRefObject(data, "host_scope_ref");
            if (scopeNode != null)
            {
                hostScopeRef = ValidateRefJson(scopeNode, ["scope"]);
            }
            return AdoptMcpContext(meta, localRunId, sessionId, hostScopeRef).ToJson();
        }
        if (operation.StartsWith("map_", StringComparison.Ordinal))
        {
            var data = RequireObject(input, "snapshot must be an object");
            JsonObject? Record(string key)
            {
                if (!data.TryGetPropertyValue(key, out var node) || node == null)
                {
                    return null;
                }
                if (node is not JsonObject obj)
                {
                    throw Invalid("product record must be an object");
                }
                return obj;
            }
            switch (operation)
            {
                case "map_ref":
                    return MapRef(
                        OptionalString(data, "product"),
                        OptionalString(data, "kind"),
                        Record("record"),
                        OptionalBool(data, "trusted"));
                case "map_nomivela_evidence":
                    return MapNomivelaEvidence(Record("record"));
                case "map_eidovela_context":
                    return MapEidovelaContext(Record("record"), OptionalString(data, "profile"));
                case "map_symbivela_record":
                    return MapSymbivelaRecord(Record("record"));
                case "map_rheovela_record":
                    return MapRheovelaRecord(Record("record"));
                case "map_aegivela_record":
                    return MapAegivelaRecord(Record("record"));
                case "map_harmovela_envelope":
                    return MapHarmovelaEnvelope(Record("record"));
                case "map_ontovela_assertion":
                    return MapOntovelaAssertion(Record("record"));
                case "map_ontovela_effect":
                    return MapOntovelaEffect(Record("record"));
                case "map_kelivela_record":
                    return MapKelivelaRecord(Record("record"));
            }
        }
        throw new ArgumentException("unknown correlation operation: " + operation);
    }
}
