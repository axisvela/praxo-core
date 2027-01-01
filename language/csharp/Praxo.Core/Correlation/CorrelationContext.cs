using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    public static CorrelationSnapshot ResolveContext(
        CorrelationSnapshot? explicitSnapshot,
        CorrelationSnapshot? ambient,
        bool untrustedExplicit = false)
    {
        if (explicitSnapshot == null && ambient == null)
        {
            throw Invalid("no context provided");
        }
        var a = ambient == null ? null : ValidateSnapshot(ambient);
        var e = explicitSnapshot == null ? null : ValidateSnapshot(explicitSnapshot, untrustedExplicit);
        if (e == null)
        {
            return a!.Copy();
        }
        if (a == null)
        {
            return e.Copy();
        }
        CheckConflict(a.RunId, e.RunId, "runId");
        CheckConflict(a.RootRunId, e.RootRunId, "rootRunId");
        CheckConflict(a.SessionId, e.SessionId, "sessionId");
        CheckConflict(a.ParentRunId, e.ParentRunId, "parentRunId");
        CheckRefConflict(a.ScopeRef, e.ScopeRef, "scopeRef");
        CheckRefConflict(a.CorrelationRef, e.CorrelationRef, "correlationRef");
        CheckRefConflict(a.SessionRef, e.SessionRef, "sessionRef");
        CheckRefConflict(a.ProcessRef, e.ProcessRef, "processRef");
        CheckRefConflict(a.CheckpointRef, e.CheckpointRef, "checkpointRef");
        var merged = a.Copy();
        var runId = string.IsNullOrEmpty(merged.RunId) ? e.RunId : merged.RunId;
        var rootRunId = string.IsNullOrEmpty(merged.RootRunId) ? e.RootRunId : merged.RootRunId;
        var sessionId = string.IsNullOrEmpty(merged.SessionId) ? e.SessionId : merged.SessionId;
        var parentRunId = string.IsNullOrEmpty(merged.ParentRunId) ? e.ParentRunId : merged.ParentRunId;
        var actionId = !string.IsNullOrEmpty(e.ActionId) ? e.ActionId : merged.ActionId;
        var attemptId = !string.IsNullOrEmpty(e.AttemptId) ? e.AttemptId : merged.AttemptId;
        var scopeRef = MergeRefField(a.ScopeRef, e.ScopeRef);
        var correlationRef = MergeRefField(a.CorrelationRef, e.CorrelationRef);
        var sessionRef = MergeRefField(a.SessionRef, e.SessionRef);
        var processRef = MergeRefField(a.ProcessRef, e.ProcessRef);
        var checkpointRef = MergeRefField(a.CheckpointRef, e.CheckpointRef);
        var domainRefs = MergeDomainRefs(a.DomainRefs, e.DomainRefs);
        var causalLinks = MergeCausalLinks(a.CausalLinks, e.CausalLinks);
        var result = new CorrelationSnapshot
        {
            RunId = runId,
            RootRunId = rootRunId,
            ParentRunId = parentRunId,
            ActionId = actionId,
            AttemptId = attemptId,
            SessionId = sessionId,
            ScopeRef = scopeRef,
            CorrelationRef = correlationRef,
            SessionRef = sessionRef,
            ProcessRef = processRef,
            CheckpointRef = checkpointRef,
            DomainRefs = domainRefs,
            CausalLinks = causalLinks,
        };
        return ValidateSnapshot(result);
    }

    private static void CheckConflict(string left, string right, string field)
    {
        if (!string.IsNullOrEmpty(left) && !string.IsNullOrEmpty(right) && left != right)
        {
            throw Conflict($"explicit and ambient disagree on {field}");
        }
    }

    private static void CheckRefConflict(CorrelationRef? left, CorrelationRef? right, string field)
    {
        if (left != null && right != null && !RefKeyEquals(left, right))
        {
            throw Conflict($"explicit and ambient disagree on {field}");
        }
    }

    private static CorrelationRef? MergeRefField(CorrelationRef? ambient, CorrelationRef? explicitRef)
    {
        if (ambient != null && explicitRef != null)
        {
            return MergeRefPair(ambient, explicitRef);
        }
        if (explicitRef != null)
        {
            return explicitRef.Copy();
        }
        return ambient?.Copy();
    }

    private static List<CorrelationRef>? MergeDomainRefs(
        List<CorrelationRef>? ambient,
        List<CorrelationRef>? explicitRefs)
    {
        var order = new List<(string, string, string, string)>();
        var map = new Dictionary<(string, string, string, string), CorrelationRef>();
        foreach (var reference in ambient ?? [])
        {
            var key = RefKey(reference);
            if (!map.ContainsKey(key))
            {
                order.Add(key);
            }
            map[key] = reference.Copy();
        }
        foreach (var reference in explicitRefs ?? [])
        {
            var key = RefKey(reference);
            if (map.TryGetValue(key, out var existing))
            {
                map[key] = existing.Copy(verified: existing.Verified || reference.Verified);
            }
            else
            {
                order.Add(key);
                map[key] = reference.Copy();
            }
        }
        if (order.Count == 0)
        {
            return null;
        }
        return order.Select(key => map[key]).ToList();
    }

    private static List<CausalLink>? MergeCausalLinks(
        List<CausalLink>? ambient,
        List<CausalLink>? explicitLinks)
    {
        var order = new List<(string, string, string, string, string)>();
        var map = new Dictionary<(string, string, string, string, string), CausalLink>();
        foreach (var link in (ambient ?? []).Concat(explicitLinks ?? []))
        {
            var key = LinkKey(link);
            if (!map.ContainsKey(key))
            {
                order.Add(key);
            }
            map[key] = new CausalLink(link.Type, link.Target.Copy());
        }
        if (order.Count == 0)
        {
            return null;
        }
        return order.Select(key => map[key]).ToList();
    }

    private static (string, string, string, string) RefKey(CorrelationRef reference)
        => (reference.Source, reference.Type, reference.Id, reference.Version ?? "");

    private static (string, string, string, string, string) LinkKey(CausalLink link)
    {
        var target = RefKey(link.Target);
        return (link.Type, target.Item1, target.Item2, target.Item3, target.Item4);
    }
}
