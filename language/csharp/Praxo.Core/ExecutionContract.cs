namespace Praxo.Core;

public enum EffectCertainty
{
    Committed,
    NoEffect,
    Unknown,
}

public sealed record EffectAssessment(EffectCertainty EffectCertainty, bool RetryAuthorized);

public static class ExecutionEffects
{
    public static EffectAssessment Assess(
        bool effectVerified = false,
        bool preEffectVerified = false,
        bool retrySafe = false)
    {
        if (effectVerified && preEffectVerified)
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", "execution: contradictory effect evidence");
        }
        var certainty = effectVerified
            ? EffectCertainty.Committed
            : preEffectVerified
                ? EffectCertainty.NoEffect
                : EffectCertainty.Unknown;
        return new EffectAssessment(certainty, retrySafe && certainty != EffectCertainty.Unknown);
    }
}

public sealed record ExecutionOutcome(
    string State,
    string? Reason,
    EffectCertainty EffectCertainty,
    bool RetryAuthorized)
{
    private static readonly string[] States = ["succeeded", "failed", "cancelled"];

    public static ExecutionOutcome FromEvidence(
        string state,
        string? reason,
        bool effectVerified = false,
        bool preEffectVerified = false,
        bool retrySafe = false)
    {
        if (!States.Contains(state))
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", $"execution: invalid state: {state}");
        }
        if (string.IsNullOrEmpty(reason))
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", "execution: reason code required");
        }
        var assessment = ExecutionEffects.Assess(effectVerified, preEffectVerified, retrySafe);
        return new ExecutionOutcome(state, reason, assessment.EffectCertainty, assessment.RetryAuthorized);
    }
}

public sealed record OutcomeRecord(
    string RunId,
    string SessionId,
    string State,
    string Reason,
    EffectCertainty EffectCertainty,
    bool RetryAuthorized);

public interface OutcomeLedger
{
    void RecordOutcome(OutcomeRecord record);
}

public sealed class MemoryOutcomeLedger : OutcomeLedger
{
    private readonly Dictionary<string, OutcomeRecord> _records = new(StringComparer.Ordinal);
    private readonly List<string> _order = new();

    public void RecordOutcome(OutcomeRecord record)
    {
        ValidateOutcome(record);
        if (!_records.ContainsKey(record.RunId))
        {
            _order.Add(record.RunId);
        }
        _records[record.RunId] = record;
    }

    public OutcomeRecord? LoadOutcome(string runId)
        => _records.TryGetValue(runId, out var record) ? record : null;

    public IReadOnlyList<OutcomeRecord> AllRecords()
        => _order.Where(_records.ContainsKey).Select(id => _records[id]).ToList();

    public static void ValidateOutcome(OutcomeRecord record)
    {
        if (string.IsNullOrEmpty(record.RunId))
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", "execution: outcome run id required");
        }
        if (record.State is not ("succeeded" or "failed" or "cancelled"))
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", $"execution: invalid state: {record.State}");
        }
        if (string.IsNullOrEmpty(record.Reason))
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", "execution: reason code required");
        }
        if (record.RetryAuthorized && record.EffectCertainty == EffectCertainty.Unknown)
        {
            throw new PraxoException("AGENT_INVALID_OPTIONS", "execution: retry requires known effect certainty");
        }
    }

    public static IReadOnlyList<Exception> SecondaryErrors(Exception error)
        => error is PraxoException praxo
            ? praxo.SecondaryErrors.ToList()
            : error.Data["praxo.secondary_errors"] is List<Exception> values
                ? values.ToList()
                : Array.Empty<Exception>();

    public static Exception AttachSecondary(Exception primary, Exception? secondary)
    {
        if (secondary == null || ReferenceEquals(primary, secondary))
        {
            return primary;
        }
        if (primary is PraxoException praxo)
        {
            praxo.AddSecondary(secondary);
        }
        else
        {
            if (primary.Data["praxo.secondary_errors"] is not List<Exception> values)
            {
                values = new List<Exception>();
                primary.Data["praxo.secondary_errors"] = values;
            }
            if (!values.Contains(secondary))
            {
                values.Add(secondary);
            }
        }
        return primary;
    }
}

public static class ExecutionMetricLabels
{
    public static readonly string[] Fields = ["code", "category", "operation"];

    public static IReadOnlyDictionary<string, string> Project(IReadOnlyDictionary<string, string> labels)
    {
        foreach (var key in labels.Keys)
        {
            if (!Fields.Contains(key))
            {
                throw new PraxoException("AGENT_INVALID_OPTIONS", $"execution: unbounded metric label: {key}");
            }
        }
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var field in Fields)
        {
            if (!labels.TryGetValue(field, out var value) || string.IsNullOrEmpty(value))
            {
                throw new PraxoException("AGENT_INVALID_OPTIONS", $"execution: missing metric label: {field}");
            }
            result[field] = value;
        }
        return result;
    }

    public static IReadOnlyDictionary<string, string> FromFailure(ErrorClass failure)
        => Project(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["code"] = failure.Code,
            ["category"] = failure.Category,
            ["operation"] = failure.Operation,
        });
}
