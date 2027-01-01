using System.Text.Json.Nodes;

namespace Praxo.Core.Correlation;

public static partial class CorrelationProfile
{
    private static CorrelationRef? ValidateHostRef(CorrelationRef? reference, string[] allowed)
        => reference == null ? null : ValidateRef(reference, allowed);

    public static CorrelationSnapshot StartRun(
        CorrelationSnapshot? parent,
        string? runId,
        string? sessionId = null,
        CorrelationHostContext? host = null)
    {
        var validRunId = ValidateId(runId);
        host ??= new CorrelationHostContext();
        var scopeRef = ValidateHostRef(host.ScopeRef, ["scope"]);
        var correlationRef = ValidateHostRef(host.CorrelationRef, ["correlation"]);
        var sessionRef = ValidateHostRef(host.SessionRef, ["session"]);
        var processRef = ValidateHostRef(host.ProcessRef, ["process"]);
        var result = new CorrelationSnapshot
        {
            RunId = validRunId,
            RootRunId = validRunId,
            SessionId = sessionId ?? "",
        };
        if (parent != null)
        {
            var validatedParent = ValidateSnapshot(parent);
            if (string.IsNullOrEmpty(validatedParent.RunId))
            {
                throw Invalid("parent run has no runId");
            }
            if (validatedParent.RunId == validRunId)
            {
                throw Invalid("spawn runId must differ from parent runId");
            }
            result = new CorrelationSnapshot
            {
                RunId = validRunId,
                RootRunId = string.IsNullOrEmpty(validatedParent.RootRunId)
                    ? validatedParent.RunId
                    : validatedParent.RootRunId,
                ParentRunId = validatedParent.RunId,
                SessionId = sessionId ?? validatedParent.SessionId,
                ScopeRef = validatedParent.ScopeRef?.Copy(),
                CorrelationRef = validatedParent.CorrelationRef?.Copy(),
                SessionRef = validatedParent.SessionRef?.Copy(),
                ProcessRef = validatedParent.ProcessRef?.Copy(),
            };
        }
        if (scopeRef != null)
        {
            result = WithScope(result, scopeRef);
        }
        if (correlationRef != null || sessionRef != null || processRef != null)
        {
            result = new CorrelationSnapshot
            {
                RunId = result.RunId,
                RootRunId = result.RootRunId,
                ParentRunId = result.ParentRunId,
                SessionId = result.SessionId,
                ScopeRef = result.ScopeRef,
                CorrelationRef = correlationRef ?? result.CorrelationRef,
                SessionRef = sessionRef ?? result.SessionRef,
                ProcessRef = processRef ?? result.ProcessRef,
                CheckpointRef = result.CheckpointRef,
                DomainRefs = result.DomainRefs,
                CausalLinks = result.CausalLinks,
            };
        }
        return ValidateSnapshot(result);
    }

    private static CorrelationSnapshot WithScope(CorrelationSnapshot snapshot, CorrelationRef scopeRef)
        => new()
        {
            RunId = snapshot.RunId,
            RootRunId = snapshot.RootRunId,
            ParentRunId = snapshot.ParentRunId,
            SessionId = snapshot.SessionId,
            ScopeRef = scopeRef,
            CorrelationRef = snapshot.CorrelationRef,
            SessionRef = snapshot.SessionRef,
            ProcessRef = snapshot.ProcessRef,
            CheckpointRef = snapshot.CheckpointRef,
            DomainRefs = snapshot.DomainRefs,
            CausalLinks = snapshot.CausalLinks,
        };

    public static CorrelationSnapshot StartAction(CorrelationSnapshot? snapshot, string? actionId)
    {
        var result = ValidateSnapshot(snapshot);
        var validActionId = ValidateId(actionId);
        var updated = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            ParentRunId = result.ParentRunId,
            ActionId = validActionId,
            SessionId = result.SessionId,
            ScopeRef = result.ScopeRef,
            CorrelationRef = result.CorrelationRef,
            SessionRef = result.SessionRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = result.CheckpointRef,
            DomainRefs = result.DomainRefs,
            CausalLinks = result.CausalLinks,
        };
        return ValidateSnapshot(updated);
    }

    public static CorrelationSnapshot StartAttempt(CorrelationSnapshot? snapshot, string? attemptId)
    {
        var result = ValidateSnapshot(snapshot);
        if (string.IsNullOrEmpty(result.ActionId))
        {
            throw Invalid("attempt requires actionId");
        }
        var validAttemptId = ValidateId(attemptId);
        if (validAttemptId == result.AttemptId)
        {
            throw Invalid("attemptId must be fresh per dispatch");
        }
        var updated = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            ParentRunId = result.ParentRunId,
            ActionId = result.ActionId,
            AttemptId = validAttemptId,
            SessionId = result.SessionId,
            ScopeRef = result.ScopeRef,
            CorrelationRef = result.CorrelationRef,
            SessionRef = result.SessionRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = result.CheckpointRef,
            DomainRefs = result.DomainRefs,
            CausalLinks = result.CausalLinks,
        };
        return ValidateSnapshot(updated);
    }

    public static CorrelationRetryDecision AuthorizeRetry(CorrelationRetryInput? input)
    {
        var certainty = input?.EffectCertainty;
        if (certainty is not ("not-started" or "proven-no-effect" or "committed" or "unknown"))
        {
            throw Invalid("unknown effectCertainty");
        }
        if (certainty == "committed")
        {
            return new CorrelationRetryDecision { AllowRetry = false, Reason = "committed-effect" };
        }
        if (certainty is "not-started" or "proven-no-effect")
        {
            return new CorrelationRetryDecision { AllowRetry = true, Reason = "no-effect-evidence" };
        }
        if (input!.Reconciled && input.EffectConfirmedAbsent)
        {
            return new CorrelationRetryDecision { AllowRetry = true, Reason = "reconciled-absent" };
        }
        if (input.Idempotent && input.HasIdempotencyKey)
        {
            return new CorrelationRetryDecision { AllowRetry = true, Reason = "idempotency-key" };
        }
        return new CorrelationRetryDecision { AllowRetry = false, Reason = "unknown-effect-no-idempotency" };
    }

    public static CorrelationRetryDecision AuthorizeRetry(JsonObject? input)
    {
        if (input == null)
        {
            throw Invalid("retry input must be an object");
        }
        if (!input.TryGetPropertyValue("effectCertainty", out var certaintyNode)
            || !CorrelationJson.IsString(certaintyNode, out var certainty)
            || certainty is not ("not-started" or "proven-no-effect" or "committed" or "unknown"))
        {
            throw Invalid("unknown effectCertainty");
        }
        bool ReadFlag(string key)
        {
            if (!input.TryGetPropertyValue(key, out var node))
            {
                return false;
            }
            if (!CorrelationJson.IsBool(node, out var value))
            {
                throw Invalid($"{key} must be boolean");
            }
            return value;
        }
        return AuthorizeRetry(new CorrelationRetryInput
        {
            EffectCertainty = certainty,
            Idempotent = ReadFlag("idempotent"),
            HasIdempotencyKey = ReadFlag("hasIdempotencyKey"),
            Reconciled = ReadFlag("reconciled"),
            EffectConfirmedAbsent = ReadFlag("effectConfirmedAbsent"),
        });
    }

    public static CorrelationSnapshot ResumeRun(
        CorrelationSnapshot? previous,
        string? newRunId,
        CorrelationRef? checkpointRef = null,
        string? relation = "resume-of",
        CorrelationRef? hostScopeRef = null)
    {
        var validatedPrevious = ValidateSnapshot(previous);
        if (string.IsNullOrEmpty(validatedPrevious.RunId))
        {
            throw Invalid("previous run has no runId");
        }
        var validNewRunId = ValidateId(newRunId);
        if (validNewRunId == validatedPrevious.RunId)
        {
            throw Invalid("resume must mint a new runId");
        }
        relation ??= "resume-of";
        if (relation is not ("resume-of" or "retry-of"))
        {
            throw Invalid("resume relation must be resume-of or retry-of");
        }
        var links = new List<CausalLink>
        {
            new(relation, new CorrelationRef("praxo-core", "run", validatedPrevious.RunId, null, true)),
        };
        var result = new CorrelationSnapshot
        {
            RunId = validNewRunId,
            RootRunId = validNewRunId,
            SessionId = validatedPrevious.SessionId,
            CorrelationRef = validatedPrevious.CorrelationRef?.Copy(),
            ProcessRef = validatedPrevious.ProcessRef?.Copy(),
        };
        CorrelationRef? validCheckpoint = null;
        if (checkpointRef != null)
        {
            validCheckpoint = ValidateRef(checkpointRef, ["checkpoint"]);
            links.Add(new CausalLink(relation, validCheckpoint.Copy()));
        }
        CorrelationRef? validScope = null;
        if (hostScopeRef != null)
        {
            validScope = ValidateRef(hostScopeRef, ["scope"]);
        }
        result = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            SessionId = result.SessionId,
            CorrelationRef = result.CorrelationRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = validCheckpoint,
            ScopeRef = validScope,
            CausalLinks = links,
        };
        return ValidateSnapshot(result);
    }

    public static CorrelationSnapshot AddCausalLink(
        CorrelationSnapshot? snapshot,
        CausalLink? link,
        bool untrusted = false)
    {
        var result = ValidateSnapshot(snapshot);
        var item = ValidateLink(link, untrusted);
        var existingLinks = result.CausalLinks ?? new List<CausalLink>();
        if (existingLinks.Any(existing => LinkKeyEquals(existing, item)))
        {
            return ValidateSnapshot(result);
        }
        if (existingLinks.Count >= MaxCausalLinks)
        {
            throw Invalid("causalLinks limit reached");
        }
        var updated = existingLinks.Select(existing => new CausalLink(existing.Type, existing.Target.Copy())).ToList();
        updated.Add(item);
        result = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            ParentRunId = result.ParentRunId,
            ActionId = result.ActionId,
            AttemptId = result.AttemptId,
            SessionId = result.SessionId,
            ScopeRef = result.ScopeRef,
            CorrelationRef = result.CorrelationRef,
            SessionRef = result.SessionRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = result.CheckpointRef,
            DomainRefs = result.DomainRefs,
            CausalLinks = updated,
        };
        return ValidateSnapshot(result);
    }

    public static CorrelationSnapshot AddDomainRef(
        CorrelationSnapshot? snapshot,
        CorrelationRef? reference,
        bool untrusted = false)
    {
        var result = ValidateSnapshot(snapshot);
        var item = ValidateRef(reference, null, untrusted);
        var existingRefs = result.DomainRefs ?? new List<CorrelationRef>();
        for (var index = 0; index < existingRefs.Count; index++)
        {
            if (RefKeyEquals(existingRefs[index], item))
            {
                var updatedRefs = existingRefs.Select(existing => existing.Copy()).ToList();
                updatedRefs[index] = existingRefs[index].Copy(verified: existingRefs[index].Verified && item.Verified);
                result = new CorrelationSnapshot
                {
                    RunId = result.RunId,
                    RootRunId = result.RootRunId,
                    ParentRunId = result.ParentRunId,
                    ActionId = result.ActionId,
                    AttemptId = result.AttemptId,
                    SessionId = result.SessionId,
                    ScopeRef = result.ScopeRef,
                    CorrelationRef = result.CorrelationRef,
                    SessionRef = result.SessionRef,
                    ProcessRef = result.ProcessRef,
                    CheckpointRef = result.CheckpointRef,
                    DomainRefs = updatedRefs,
                    CausalLinks = result.CausalLinks,
                };
                return ValidateSnapshot(result);
            }
        }
        if (existingRefs.Count >= MaxDomainRefs)
        {
            throw Invalid("domainRefs limit reached");
        }
        var nextRefs = existingRefs.Select(existing => existing.Copy()).ToList();
        nextRefs.Add(item);
        result = new CorrelationSnapshot
        {
            RunId = result.RunId,
            RootRunId = result.RootRunId,
            ParentRunId = result.ParentRunId,
            ActionId = result.ActionId,
            AttemptId = result.AttemptId,
            SessionId = result.SessionId,
            ScopeRef = result.ScopeRef,
            CorrelationRef = result.CorrelationRef,
            SessionRef = result.SessionRef,
            ProcessRef = result.ProcessRef,
            CheckpointRef = result.CheckpointRef,
            DomainRefs = nextRefs,
            CausalLinks = result.CausalLinks,
        };
        return ValidateSnapshot(result);
    }

    private static bool RefKeyEquals(CorrelationRef left, CorrelationRef right)
        => left.Source == right.Source && left.Type == right.Type && left.Id == right.Id
            && (left.Version ?? "") == (right.Version ?? "");

    private static bool LinkKeyEquals(CausalLink left, CausalLink right)
        => left.Type == right.Type && RefKeyEquals(left.Target, right.Target);

    private static CorrelationRef MergeRefPair(CorrelationRef ambient, CorrelationRef explicitRef)
        => explicitRef.Copy(verified: ambient.Verified && explicitRef.Verified);
}
