using System.Globalization;
using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    private static readonly Dictionary<string, Dictionary<string, string>> ProductTypes = new(StringComparer.Ordinal)
    {
        ["nomivela"] = new(StringComparer.Ordinal)
        {
            ["registryAgent"] = "registryAgent",
            ["namespace"] = "namespace",
            ["instance"] = "instance",
            ["evidence"] = "external",
        },
        ["eidovela"] = new(StringComparer.Ordinal)
        {
            ["verifiedContext"] = "principal",
        },
        ["symbivela"] = new(StringComparer.Ordinal)
        {
            ["approval"] = "approval",
            ["humanDecision"] = "humanDecision",
        },
        ["rheovela"] = new(StringComparer.Ordinal)
        {
            ["process"] = "process",
            ["event"] = "event",
        },
        ["aegivela"] = new(StringComparer.Ordinal)
        {
            ["policyEvaluation"] = "policyEvaluation",
            ["policyDecision"] = "policyDecision",
            ["approval"] = "approval",
            ["grant"] = "grant",
            ["evidence"] = "external",
        },
        ["harmovela"] = new(StringComparer.Ordinal)
        {
            ["envelope"] = "correlation",
            ["event"] = "event",
        },
        ["kelivela"] = new(StringComparer.Ordinal)
        {
            ["sandbox"] = "sandbox",
            ["operation"] = "operation",
        },
        ["ontovela"] = new(StringComparer.Ordinal)
        {
            ["twin"] = "twin",
            ["assertion"] = "assertion",
            ["snapshot"] = "snapshot",
            ["effect"] = "effect",
            ["receipt"] = "receipt",
        },
    };

    private static readonly string[] ProductWorldStateKinds =
        ["observed", "reported", "derived", "inferred", "predicted", "simulated"];

    private static readonly string[] ProductWorldBasisStatuses =
        ["ready", "stale", "unknown", "conflicted"];

    private static readonly string[] ProductRealBasisAllowedKinds =
        ["observed", "reported", "derived"];

    private static string RequireText(JsonObject record, string key, string? label = null)
    {
        if (!record.TryGetPropertyValue(key, out var node)
            || !CorrelationJson.IsString(node, out var text)
            || string.IsNullOrEmpty(text) || text != text.Trim()
            || CorrelationJson.HasControl(text))
        {
            throw Invalid($"{label ?? key} must be a non-empty trimmed string");
        }
        return text;
    }

    private static JsonObject RequireRecord(JsonObject? record, string label)
    {
        if (record == null)
        {
            throw Invalid($"{label} must be an object");
        }
        return record;
    }

    private static bool Truthy(JsonNode? node)
    {
        if (node == null)
        {
            return false;
        }
        if (node is JsonValue value)
        {
            if (value.TryGetValue<string>(out var text))
            {
                return text.Length > 0;
            }
            if (value.TryGetValue<bool>(out var flag))
            {
                return flag;
            }
            if (value.TryGetValue<double>(out var number))
            {
                return number != 0;
            }
            return true;
        }
        if (node is JsonArray array)
        {
            return array.Count > 0;
        }
        if (node is JsonObject obj)
        {
            return obj.Count > 0;
        }
        return false;
    }

    private static JsonNode? FallbackNode(JsonObject record, string primary, string secondary)
    {
        if (record.TryGetPropertyValue(primary, out var primaryNode) && Truthy(primaryNode))
        {
            return primaryNode!.DeepClone();
        }
        if (record.TryGetPropertyValue(secondary, out var secondaryNode))
        {
            return secondaryNode?.DeepClone();
        }
        return null;
    }

    public static JsonObject MapRef(
        string? product,
        string? kind,
        JsonObject? record,
        bool trusted = false)
    {
        if (product == null || !ProductTypes.TryGetValue(product, out var mapping))
        {
            throw Invalid("unknown product: " + (product ?? ""));
        }
        if (kind == null || !mapping.TryGetValue(kind, out var coreType))
        {
            throw Invalid($"unknown {product} mapping kind: {kind ?? ""}");
        }
        var source = RequireRecord(record, "product record");
        var id = RequireText(source, "id");
        var reference = new JsonObject
        {
            ["source"] = product,
            ["type"] = coreType,
            ["id"] = id,
        };
        if (source.TryGetPropertyValue("version", out var versionNode))
        {
            if (!CorrelationJson.IsString(versionNode, out _))
            {
                throw Invalid("version must be a non-empty trimmed string");
            }
            reference["version"] = RequireText(source, "version");
        }
        var verified = false;
        if (source.TryGetPropertyValue("verified", out var verifiedNode))
        {
            if (!CorrelationJson.IsBool(verifiedNode, out verified))
            {
                throw Invalid("verified must be boolean");
            }
        }
        reference["verified"] = trusted && verified;
        return ValidateRefJson(reference, [coreType], untrusted: !trusted).ToJson();
    }

    public static JsonObject MapNomivelaEvidence(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "NOMIVELA evidence");
        var source = RequireText(sourceRecord, "source", "evidence source");
        var correlationId = RequireText(sourceRecord, "correlationId", "evidence correlationId");
        string evidenceId;
        if (sourceRecord.TryGetPropertyValue("id", out var idNode) && Truthy(idNode))
        {
            if (!CorrelationJson.IsString(idNode, out evidenceId))
            {
                throw Invalid("NOMIVELA evidence id must be a string");
            }
        }
        else
        {
            evidenceId = $"{source}:{correlationId}";
        }
        var mapped = new JsonObject { ["id"] = evidenceId };
        if (sourceRecord.TryGetPropertyValue("version", out var versionNode))
        {
            mapped["version"] = versionNode?.DeepClone();
        }
        return MapRef("nomivela", "evidence", mapped, false);
    }

    public static JsonObject MapEidovelaContext(JsonObject? record, string? profile)
    {
        var sourceRecord = RequireRecord(record, "EIDOVELA verified context");
        if (profile is not ("v2" or "v3"))
        {
            throw Invalid("EIDOVELA profile must be v2 or v3");
        }
        var issuer = RequireText(sourceRecord, "issuer", "EIDOVELA issuer");
        string subjectId;
        if (sourceRecord.TryGetPropertyValue("subjectRef", out var subjectNode) && subjectNode is JsonObject subject)
        {
            subjectId = RequireText(subject, "id", "EIDOVELA subjectRef.id");
        }
        else if (sourceRecord.TryGetPropertyValue("subjectRef", out subjectNode)
            && CorrelationJson.IsString(subjectNode, out _))
        {
            subjectId = RequireText(sourceRecord, "subjectRef", "EIDOVELA subjectRef");
        }
        else
        {
            throw Invalid("EIDOVELA verified context requires subjectRef");
        }
        string? namespaceValue = null;
        if (profile == "v3")
        {
            if (sourceRecord.ContainsKey("tenant_id"))
            {
                throw Invalid("EIDOVELA v3 uses namespace, not legacy tenant_id");
            }
            namespaceValue = RequireText(sourceRecord, "namespace", "EIDOVELA v3 namespace");
        }
        var compositeId = $"{issuer}:{namespaceValue ?? "-"}:{subjectId}";
        var principalRecord = new JsonObject
        {
            ["id"] = compositeId,
            ["version"] = profile,
        };
        if (sourceRecord.TryGetPropertyValue("verified", out var verifiedNode))
        {
            principalRecord["verified"] = verifiedNode?.DeepClone();
        }
        else
        {
            principalRecord["verified"] = false;
        }
        var result = new JsonObject
        {
            ["profile"] = profile,
            ["issuer"] = issuer,
            ["principalRef"] = MapRef("eidovela", "verifiedContext", principalRecord, false),
            ["namespace"] = namespaceValue,
        };
        if (profile == "v2" && sourceRecord.TryGetPropertyValue("tenant_id", out var tenantNode))
        {
            if (!CorrelationJson.IsString(tenantNode, out var rawTenant) || string.IsNullOrWhiteSpace(rawTenant))
            {
                throw Invalid("EIDOVELA raw tenant_id invalid");
            }
            result["rawTenantClaim"] = rawTenant;
        }
        return result;
    }

    public static JsonObject MapSymbivelaRecord(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "SYMBIVELA record");
        if (!sourceRecord.TryGetPropertyValue("kind", out var kindNode)
            || !CorrelationJson.IsString(kindNode, out var kind))
        {
            throw Invalid("unknown SYMBIVELA mapping kind");
        }
        string? coreKind;
        string? primary;
        if (kind == "approval")
        {
            coreKind = "approval";
            primary = "approval_id";
        }
        else if (kind == "humanDecision")
        {
            coreKind = "humanDecision";
            primary = "decision_id";
        }
        else
        {
            throw Invalid("unknown SYMBIVELA mapping kind");
        }
        var mapped = new JsonObject
        {
            ["id"] = FallbackNode(sourceRecord, primary, "id"),
        };
        if (sourceRecord.TryGetPropertyValue("version", out var versionNode))
        {
            mapped["version"] = versionNode?.DeepClone();
        }
        return MapRef("symbivela", coreKind, mapped, false);
    }

    public static JsonObject MapRheovelaRecord(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "RHEOVELA record");
        if (!sourceRecord.TryGetPropertyValue("kind", out var kindNode)
            || !CorrelationJson.IsString(kindNode, out var kind))
        {
            throw Invalid("unknown RHEOVELA mapping kind");
        }
        JsonObject reference;
        if (kind == "process")
        {
            var mapped = new JsonObject
            {
                ["id"] = FallbackNode(sourceRecord, "stream_id", "id"),
            };
            reference = MapRef("rheovela", "process", mapped, false);
        }
        else if (kind == "event")
        {
            var mapped = new JsonObject
            {
                ["id"] = RequireText(sourceRecord, "id"),
            };
            reference = MapRef("rheovela", "event", mapped, false);
        }
        else
        {
            throw Invalid("unknown RHEOVELA mapping kind");
        }
        return new JsonObject
        {
            ["ref"] = reference,
            ["orderingAuthority"] = "rheovela",
        };
    }

    public static JsonObject MapAegivelaRecord(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "AEGIVELA record");
        var kind = RequireText(sourceRecord, "kind");
        if (kind is not ("policyEvaluation" or "policyDecision" or "approval" or "grant" or "evidence"))
        {
            throw Invalid("unknown AEGIVELA mapping kind");
        }
        var mapped = new JsonObject
        {
            ["id"] = sourceRecord.TryGetPropertyValue("id", out var idNode) ? idNode?.DeepClone() : null,
        };
        if (sourceRecord.TryGetPropertyValue("version", out var versionNode))
        {
            mapped["version"] = versionNode?.DeepClone();
        }
        return new JsonObject
        {
            ["ref"] = MapRef("aegivela", kind, mapped, false),
        };
    }
}
