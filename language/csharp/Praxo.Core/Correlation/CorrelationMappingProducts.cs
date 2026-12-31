using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    public static JsonObject MapHarmovelaEnvelope(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "Harmovela envelope");
        var envelopeId = RequireText(sourceRecord, "id");
        RequireText(sourceRecord, "source");
        var eventRef = MapRef("harmovela", "event", new JsonObject { ["id"] = envelopeId }, false);
        var causalLinks = new JsonArray();
        var result = new JsonObject
        {
            ["eventRef"] = eventRef,
            ["causalLinks"] = causalLinks,
        };
        if (sourceRecord.TryGetPropertyValue("correlation_id", out _))
        {
            result["correlationRef"] = new JsonObject
            {
                ["source"] = "harmovela",
                ["type"] = "correlation",
                ["id"] = RequireText(sourceRecord, "correlation_id"),
                ["verified"] = false,
            };
        }
        if (sourceRecord.TryGetPropertyValue("causation_id", out _))
        {
            causalLinks.Add(new JsonObject
            {
                ["type"] = "triggered-by",
                ["target"] = new JsonObject
                {
                    ["source"] = "harmovela",
                    ["type"] = "event",
                    ["id"] = RequireText(sourceRecord, "causation_id"),
                    ["verified"] = false,
                },
            });
        }
        return result;
    }

    private static void ValidateObserved(JsonObject record, string label)
    {
        if (!record.TryGetPropertyValue("sourceVerified", out var verifiedNode)
            || !CorrelationJson.IsBool(verifiedNode, out var verified)
            || !verified)
        {
            throw Invalid($"{label}: observed state requires sourceVerified");
        }
        if (!record.TryGetPropertyValue("sourceClass", out var classNode)
            || !CorrelationJson.IsString(classNode, out var sourceClass)
            || sourceClass != "independent-observer")
        {
            throw Invalid($"{label}: observed state requires independent-observer");
        }
        if (!record.TryGetPropertyValue("evidenceRef", out var evidenceNode)
            || evidenceNode is not JsonObject evidence || evidence.Count == 0)
        {
            throw Invalid($"{label}: observed state requires evidenceRef");
        }
        ValidateRefJson(evidence);
    }

    public static JsonObject MapOntovelaAssertion(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "ONTOVELA StateAssertion");
        var assertionId = RequireText(sourceRecord, "id");
        RequireText(sourceRecord, "source");
        var stateKind = RequireText(sourceRecord, "stateKind");
        if (!ProductWorldStateKinds.Contains(stateKind, StringComparer.Ordinal))
        {
            throw Invalid("ONTOVELA stateKind not in frozen enum");
        }
        string basisStatus;
        if (sourceRecord.TryGetPropertyValue("basisStatus", out var basisNode))
        {
            if (!CorrelationJson.IsString(basisNode, out var basisText))
            {
                throw Invalid("ONTOVELA basisStatus not in frozen enum");
            }
            basisStatus = basisText;
        }
        else
        {
            basisStatus = "ready";
        }
        if (!ProductWorldBasisStatuses.Contains(basisStatus, StringComparer.Ordinal))
        {
            throw Invalid("ONTOVELA basisStatus not in frozen enum");
        }
        if (basisStatus == "ready"
            && !ProductRealBasisAllowedKinds.Contains(stateKind, StringComparer.Ordinal))
        {
            throw Invalid("ONTOVELA ready basis requires observed, reported or derived state");
        }
        if (stateKind == "observed")
        {
            ValidateObserved(sourceRecord, "ONTOVELA assertion");
        }
        var result = new JsonObject
        {
            ["assertionRef"] = MapRef("ontovela", "assertion", new JsonObject { ["id"] = assertionId }, false),
            ["stateKind"] = stateKind,
            ["basisStatus"] = basisStatus,
        };
        if (sourceRecord.TryGetPropertyValue("evidenceRef", out var evidenceNode))
        {
            if (evidenceNode is not JsonObject evidence)
            {
                throw Invalid("ref must be an object");
            }
            result["evidenceRef"] = ValidateRefJson(evidence, null, untrusted: true).ToJson();
        }
        return result;
    }

    public static JsonObject MapOntovelaEffect(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "ONTOVELA effect");
        var effectId = RequireText(sourceRecord, "effectId");
        var stateKind = RequireText(sourceRecord, "stateKind");
        if (!ProductWorldStateKinds.Contains(stateKind, StringComparer.Ordinal))
        {
            throw Invalid("ONTOVELA effect stateKind is required and must be in frozen enum");
        }
        if (stateKind == "observed")
        {
            ValidateObserved(sourceRecord, "ONTOVELA effect");
        }
        if (!sourceRecord.TryGetPropertyValue("evidenceRef", out var evidenceNode)
            || evidenceNode is not JsonObject evidence)
        {
            throw Invalid("ONTOVELA effect requires evidenceRef");
        }
        var effectRef = MapRef("ontovela", "effect", new JsonObject { ["id"] = effectId }, false);
        string assertionId;
        if (sourceRecord.TryGetPropertyValue("assertionId", out var assertionNode)
            && Truthy(assertionNode))
        {
            if (!CorrelationJson.IsString(assertionNode, out assertionId))
            {
                throw Invalid("ONTOVELA assertionId must be a string");
            }
        }
        else
        {
            assertionId = $"effect:{effectId}";
        }
        var assertionRef = MapRef("ontovela", "assertion", new JsonObject { ["id"] = assertionId }, false);
        return new JsonObject
        {
            ["effectRef"] = effectRef,
            ["assertionRef"] = assertionRef,
            ["stateKind"] = stateKind,
            ["evidenceRef"] = ValidateRefJson(evidence, null, untrusted: true).ToJson(),
        };
    }

    public static JsonObject MapKelivelaRecord(JsonObject? record)
    {
        var sourceRecord = RequireRecord(record, "Kelivela record");
        if (!sourceRecord.TryGetPropertyValue("kind", out var kindNode)
            || !CorrelationJson.IsString(kindNode, out var kind)
            || kind is not ("sandbox" or "operation"))
        {
            throw Invalid("unknown Kelivela mapping kind");
        }
        var reference = MapRef("kelivela", kind, new JsonObject { ["id"] = RequireText(sourceRecord, "id") }, false);
        return new JsonObject
        {
            ["ref"] = reference,
        };
    }
}
