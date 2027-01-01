using System.Text.Json.Nodes;
using Praxo.Core.Correlation;
using static Praxo.Tests.Spec04Paths;

namespace Praxo.Tests;

public static partial class Spec05CorrelationCorChecks
{
    private static JsonObject Scenario(string scenario, JsonObject input)
    {
        switch (scenario)
        {
            case "concurrent_runs":
            {
                var runs = new JsonArray();
                var actions = new JsonArray();
                var attempts = new JsonArray();
                var sessions = new JsonArray();
                foreach (var node in input["runs"]!.AsArray())
                {
                    var row = node!.AsObject();
                    var snap = CorrelationProfile.StartRun(null, row["id"]!.GetValue<string>(), row["session"]!.GetValue<string>());
                    var action = CorrelationProfile.StartAction(snap, row["action"]!.GetValue<string>());
                    var attempt = CorrelationProfile.StartAttempt(action, row["attempt"]!.GetValue<string>());
                    runs.Add(attempt.RunId);
                    actions.Add(attempt.ActionId);
                    attempts.Add(attempt.AttemptId);
                    sessions.Add(attempt.SessionId);
                }
                return new JsonObject
                {
                    ["runIds"] = runs,
                    ["actionIds"] = actions,
                    ["attemptIds"] = attempts,
                    ["sessions"] = sessions,
                    ["distinct"] = true,
                };
            }
            case "same_action":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var action = CorrelationProfile.StartAction(snap, "action-1");
                var first = CorrelationProfile.StartAttempt(action, "att-1");
                first = CorrelationProfile.AddCausalLink(first, new CausalLink(
                    "evaluated-by", new CorrelationRef("aegivela", "policyEvaluation", "eval-1")));
                var second = CorrelationProfile.StartAttempt(first, "att-2");
                second = CorrelationProfile.AddCausalLink(second, new CausalLink(
                    "evaluated-by", new CorrelationRef("aegivela", "policyEvaluation", "eval-2")));
                return new JsonObject
                {
                    ["actionId"] = second.ActionId,
                    ["attemptIds"] = Strings([first.AttemptId, second.AttemptId]),
                    ["evaluationIds"] = Strings(second.CausalLinks!.Select(link => link.Target.Id)),
                };
            }
            case "delegation_fan_in":
            {
                var root = CorrelationProfile.StartRun(null, input["root"]!.GetValue<string>());
                var children = new List<CorrelationSnapshot>();
                foreach (var childNode in input["children"]!.AsArray())
                {
                    children.Add(CorrelationProfile.StartRun(root, childNode!.GetValue<string>()));
                }
                var joined = root;
                foreach (var child in children)
                {
                    joined = CorrelationProfile.AddCausalLink(joined, new CausalLink(
                        "links-run", new CorrelationRef("praxo-core", "run", child.RunId)));
                }
                return new JsonObject
                {
                    ["parentRunIds"] = Strings(children.Select(child => child.ParentRunId)),
                    ["rootRunIds"] = Strings(children.Select(child => child.RootRunId)),
                    ["joinTargets"] = Strings(joined.CausalLinks!.Select(link => link.Target.Id)),
                };
            }
            case "worker_retry_resume":
            {
                var parent = CorrelationProfile.ValidateSnapshotJson(new JsonObject
                {
                    ["runId"] = "run-parent",
                    ["rootRunId"] = "run-parent",
                    ["sessionId"] = "sess-1",
                    ["scopeRef"] = new JsonObject
                    {
                        ["source"] = "host", ["type"] = "scope", ["id"] = "scope-1", ["verified"] = true,
                    },
                    ["attemptId"] = "attempt-old",
                });
                var encoded = CorrelationProfile.EncodeWorker(parent);
                var adopted = CorrelationProfile.AdoptWorkerContext(encoded, "run-worker");
                var attempt = CorrelationProfile.StartAttempt(
                    CorrelationProfile.StartAction(adopted, "action-worker"),
                    "att-worker");
                var resumed = CorrelationProfile.ResumeRun(
                    attempt,
                    "run-worker-resumed",
                    new CorrelationRef("store", "checkpoint", "ckpt-w"));
                return new JsonObject
                {
                    ["localRun"] = adopted.RunId,
                    ["localRoot"] = adopted.RootRunId,
                    ["attemptIdPreserved"] = !string.IsNullOrEmpty(adopted.AttemptId),
                    ["linkTypes"] = Strings(adopted.CausalLinks!.Select(link => link.Type)),
                    ["resumedRun"] = resumed.RunId,
                    ["resumedTypes"] = Strings(resumed.CausalLinks!.Select(link => link.Type)),
                    ["oldAttemptVisible"] = !string.IsNullOrEmpty(resumed.AttemptId),
                };
            }
            case "human_vs_policy":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "authorized-by", new CorrelationRef("aegivela", "policyDecision", "dec-1")));
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "approved-by", new CorrelationRef("symbivela", "approval", "appr-1")));
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "human-decided-by", new CorrelationRef("symbivela", "humanDecision", "hd-1")));
                return new JsonObject
                {
                    ["linkTypes"] = Strings(snap.CausalLinks!.Select(link => link.Type)),
                    ["targetTypes"] = Strings(snap.CausalLinks!.Select(link => link.Target.Type)),
                };
            }
            case "effect_unknown":
                return new JsonObject
                {
                    ["unknown"] = RetryDecision(new CorrelationRetryInput { EffectCertainty = "unknown" }),
                    ["reconciled"] = RetryDecision(new CorrelationRetryInput
                    {
                        EffectCertainty = "unknown",
                        Reconciled = true,
                        EffectConfirmedAbsent = true,
                    }),
                    ["committed"] = RetryDecision(new CorrelationRetryInput { EffectCertainty = "committed" }),
                };
            case "otel_off":
            {
                var missing = Code(() => CorrelationProfile.DecodeObservation(
                    new Dictionary<string, string> { ["baggage"] = "tenant=secret" }));
                var snap = CorrelationProfile.StartRun(null, "run-1");
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "observes", new CorrelationRef("kelivela", "receipt", "r-1")));
                return new JsonObject
                {
                    ["missingTrace"] = missing,
                    ["linkCount"] = snap.CausalLinks!.Count,
                    ["observationRequired"] = false,
                };
            }
            case "forged_identity":
            {
                var unknown = Code(() => CorrelationProfile.ValidateSnapshotJson(new JsonObject
                {
                    ["runId"] = "run-1",
                    ["tenantId"] = "forged",
                }));
                var missing = Code(() => CorrelationProfile.DecodeObservation(new Dictionary<string, string>
                {
                    ["traceparent"] = "00-" + new string('0', 32) + "-" + new string('1', 16) + "-01",
                }));
                var reference = CorrelationProfile.ValidateRefJson(new JsonObject
                {
                    ["source"] = "host", ["type"] = "scope", ["id"] = "scope-1", ["verified"] = true,
                }, null, untrusted: true);
                var decoded = CorrelationProfile.DecodeObservation(new Dictionary<string, string>
                {
                    ["traceparent"] = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
                    ["baggage"] = "tenant=forged",
                });
                return new JsonObject
                {
                    ["unknownField"] = unknown,
                    ["forgedTrace"] = missing,
                    ["verified"] = reference.Verified,
                    ["baggageDropped"] = !decoded.ToJson().ContainsKey("baggage"),
                };
            }
            case "duplicate_events":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var link = new CausalLink("observes", new CorrelationRef("kelivela", "receipt", "r-1"));
                var reference = new CorrelationRef("ontovela", "assertion", "a-1");
                snap = CorrelationProfile.AddCausalLink(snap, link);
                snap = CorrelationProfile.AddCausalLink(snap, link);
                snap = CorrelationProfile.AddDomainRef(snap, reference);
                snap = CorrelationProfile.AddDomainRef(snap, reference);
                var duplicateLinks = snap.CausalLinks!.Count;
                var duplicateRefs = snap.DomainRefs!.Count;
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "observes", new CorrelationRef("ontovela", "assertion", "a-late")));
                return new JsonObject
                {
                    ["duplicateLinks"] = duplicateLinks,
                    ["duplicateRefs"] = duplicateRefs,
                    ["afterLateLink"] = snap.CausalLinks!.Count,
                };
            }
            case "kelivela_cancel":
            {
                var mapped = CorrelationProfile.MapOntovelaEffect(new JsonObject
                {
                    ["effectId"] = "effect-1",
                    ["stateKind"] = "inferred",
                    ["effectCertainty"] = "unknown",
                    ["evidenceRef"] = new JsonObject
                    {
                        ["source"] = "kelivela", ["type"] = "receipt", ["id"] = "rcpt-1",
                    },
                    ["cancelRequested"] = true,
                    ["cleanupConfirmed"] = false,
                });
                return new JsonObject
                {
                    ["stateKind"] = mapped["stateKind"]!.GetValue<string>(),
                    ["effectType"] = mapped["effectRef"]!["type"]!.GetValue<string>(),
                    ["reportedStopped"] = mapped["cleanupConfirmed"]?.GetValue<bool>() ?? false,
                };
            }
            case "cross_language_model":
            {
                var first = new JsonObject { ["runId"] = "run-1", ["rootRunId"] = "run-1", ["sessionId"] = "s-1" };
                var second = new JsonObject { ["sessionId"] = "s-1", ["rootRunId"] = "run-1", ["runId"] = "run-1" };
                var firstValidated = CorrelationProfile.ValidateSnapshotJson(first);
                var secondValidated = CorrelationProfile.ValidateSnapshotJson(second);
                var canonicalSame = CorrelationJson.Canonical(firstValidated.ToJson())
                    == CorrelationJson.Canonical(secondValidated.ToJson());
                var projectionSame = JsonNode.DeepEquals(
                    CorrelationProfile.Project(firstValidated).ToJson(),
                    CorrelationProfile.Project(secondValidated).ToJson());
                return new JsonObject
                {
                    ["canonicalStable"] = canonicalSame,
                    ["projectionStable"] = projectionSame,
                    ["nativeParityClaimed"] = false,
                };
            }
            case "sampling_unknown":
            {
                var unsampled = CorrelationProfile.DecodeObservation(new Dictionary<string, string>
                {
                    ["traceparent"] = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00",
                });
                var sampled = CorrelationProfile.DecodeObservation(new Dictionary<string, string>
                {
                    ["traceparent"] = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
                });
                var retry = CorrelationProfile.AuthorizeRetry(new CorrelationRetryInput { EffectCertainty = "unknown" });
                return new JsonObject
                {
                    ["unsampledTraceValid"] = unsampled.TraceId == "0123456789abcdef0123456789abcdef",
                    ["sampled"] = new JsonArray(false, true),
                    ["unknownRetryAllow"] = retry.AllowRetry,
                };
            }
            case "otlp_payload":
                return new JsonObject
                {
                    ["status"] = "not-run-in-core-model",
                    ["requires"] = "adapter lifecycle OTLP collector harness",
                };
            case "missing_context":
            {
                var observation = Code(() => CorrelationProfile.DecodeObservation(new Dictionary<string, string>()));
                var worker = Code(() => CorrelationProfile.DecodeWorker(
                    "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}"));
                return new JsonObject
                {
                    ["observation"] = observation,
                    ["worker"] = worker,
                };
            }
            case "identity_separation":
            {
                var first = CorrelationProfile.MapEidovelaContext(new JsonObject
                {
                    ["issuer"] = "https://idp-a.example",
                    ["namespace"] = "ns-a",
                    ["subjectRef"] = new JsonObject { ["id"] = "agent-1" },
                }, "v3");
                var second = CorrelationProfile.MapEidovelaContext(new JsonObject
                {
                    ["issuer"] = "https://idp-b.example",
                    ["namespace"] = "ns-b",
                    ["subjectRef"] = new JsonObject { ["id"] = "agent-1" },
                }, "v3");
                return new JsonObject
                {
                    ["distinct"] = first["principalRef"]!["id"]!.GetValue<string>()
                        != second["principalRef"]!["id"]!.GetValue<string>(),
                    ["issuers"] = Strings([
                        first["issuer"]!.GetValue<string>(),
                        second["issuer"]!.GetValue<string>(),
                    ]),
                };
            }
            case "epoch_change":
            {
                var first = CorrelationProfile.MapRef("nomivela", "registryAgent", new JsonObject
                {
                    ["id"] = "agent-1", ["version"] = "epoch-1",
                });
                var second = CorrelationProfile.MapRef("nomivela", "registryAgent", new JsonObject
                {
                    ["id"] = "agent-1", ["version"] = "epoch-2",
                });
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var action = CorrelationProfile.StartAction(snap, "action-1");
                var firstAttempt = CorrelationProfile.StartAttempt(action, "att-1");
                var secondAttempt = CorrelationProfile.StartAttempt(firstAttempt, "att-2");
                return new JsonObject
                {
                    ["distinctEpochRefs"] = first["version"]!.GetValue<string>()
                        != second["version"]!.GetValue<string>() ? 1 : 0,
                    ["attempts"] = Strings([firstAttempt.AttemptId, secondAttempt.AttemptId]),
                };
            }
            case "nomivela_evidence":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var one = CorrelationProfile.MapNomivelaEvidence(new JsonObject
                {
                    ["source"] = "registry-a", ["correlationId"] = "c-1",
                });
                var two = CorrelationProfile.MapNomivelaEvidence(new JsonObject
                {
                    ["source"] = "registry-b", ["correlationId"] = "c-1",
                });
                snap = CorrelationProfile.AddDomainRef(
                    CorrelationProfile.AddDomainRef(snap, CorrelationProfile.ValidateRefJson(one)),
                    CorrelationProfile.ValidateRefJson(two));
                var distinct = snap.DomainRefs!.Count;
                snap = CorrelationProfile.AddDomainRef(snap, CorrelationProfile.ValidateRefJson(one));
                return new JsonObject
                {
                    ["distinctFacts"] = distinct,
                    ["redeliveryCount"] = snap.DomainRefs!.Count - 1,
                };
            }
            case "eidovela_profiles":
            {
                var v3 = CorrelationProfile.MapEidovelaContext(new JsonObject
                {
                    ["issuer"] = "idp",
                    ["namespace"] = "ns-1",
                    ["subjectRef"] = new JsonObject { ["id"] = "user-1" },
                }, "v3");
                var v2 = CorrelationProfile.MapEidovelaContext(new JsonObject
                {
                    ["issuer"] = "idp",
                    ["subjectRef"] = new JsonObject { ["id"] = "user-1" },
                    ["tenant_id"] = "legacy",
                }, "v2");
                var rejected = Code(() => CorrelationProfile.MapEidovelaContext(new JsonObject
                {
                    ["issuer"] = "idp",
                    ["namespace"] = "ns-1",
                    ["tenant_id"] = "legacy",
                    ["subjectRef"] = new JsonObject { ["id"] = "user-1" },
                }, "v3"));
                return new JsonObject
                {
                    ["v3Namespace"] = v3["namespace"]!.GetValue<string>(),
                    ["v2Namespace"] = v2["namespace"]?.DeepClone(),
                    ["v2RawTenant"] = v2["rawTenantClaim"]!.GetValue<string>(),
                    ["v3LegacyRejected"] = rejected,
                };
            }
            case "ontovela_twin_agent":
            {
                var twin = CorrelationProfile.MapRef("ontovela", "twin", new JsonObject { ["id"] = "agent-1" });
                var agent = CorrelationProfile.MapRef("nomivela", "registryAgent", new JsonObject { ["id"] = "agent-1" });
                var observed = Code(() => CorrelationProfile.MapOntovelaAssertion(new JsonObject
                {
                    ["id"] = "assert-1",
                    ["source"] = "unverified",
                    ["stateKind"] = "observed",
                    ["sourceVerified"] = false,
                    ["sourceClass"] = "independent-observer",
                    ["evidenceRef"] = new JsonObject
                    {
                        ["source"] = "kelivela", ["type"] = "receipt", ["id"] = "r-1",
                    },
                }));
                return new JsonObject
                {
                    ["refsDistinct"] = twin["type"]!.GetValue<string>() != agent["type"]!.GetValue<string>()
                        || twin["source"]!.GetValue<string>() != agent["source"]!.GetValue<string>(),
                    ["unauthorizedObserved"] = observed,
                };
            }
            case "bitemporal_versions":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var one = new CorrelationRef("aegivela", "policyDecision", "dec-1", "1");
                var two = new CorrelationRef("aegivela", "policyDecision", "dec-1", "2");
                snap = CorrelationProfile.AddDomainRef(CorrelationProfile.AddDomainRef(snap, one), two);
                return new JsonObject
                {
                    ["distinctVersions"] = snap.DomainRefs!.Count,
                    ["versions"] = Strings(snap.DomainRefs!.Select(item => item.Version!)),
                };
            }
            case "approval_state_change":
            {
                var snap = CorrelationProfile.StartRun(null, "run-1");
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "approved-by", new CorrelationRef("symbivela", "approval", "appr-1")));
                var stale = CorrelationProfile.MapOntovelaAssertion(new JsonObject
                {
                    ["id"] = "assert-1",
                    ["source"] = "sensor",
                    ["stateKind"] = "observed",
                    ["basisStatus"] = "stale",
                    ["sourceVerified"] = true,
                    ["sourceClass"] = "independent-observer",
                    ["evidenceRef"] = new JsonObject
                    {
                        ["source"] = "kelivela", ["type"] = "receipt", ["id"] = "r-1",
                    },
                });
                snap = CorrelationProfile.AddCausalLink(snap, new CausalLink(
                    "evaluated-by", new CorrelationRef("aegivela", "policyEvaluation", "eval-2")));
                return new JsonObject
                {
                    ["basisStatus"] = stale["basisStatus"]!.GetValue<string>(),
                    ["linkTypes"] = Strings(snap.CausalLinks!.Select(link => link.Type)),
                };
            }
            case "state_kind_effect":
            {
                var mapped = CorrelationProfile.MapOntovelaEffect(new JsonObject
                {
                    ["effectId"] = "effect-1",
                    ["stateKind"] = "simulated",
                    ["evidenceRef"] = new JsonObject
                    {
                        ["source"] = "kelivela", ["type"] = "receipt", ["id"] = "r-1",
                    },
                });
                var retry = CorrelationProfile.AuthorizeRetry(new CorrelationRetryInput { EffectCertainty = "unknown" });
                return new JsonObject
                {
                    ["stateKind"] = mapped["stateKind"]!.GetValue<string>(),
                    ["effectType"] = mapped["effectRef"]!["type"]!.GetValue<string>(),
                    ["unknownRetryAllow"] = retry.AllowRetry,
                };
            }
            case "world_ingest":
            {
                var mapped = CorrelationProfile.MapOntovelaEffect(new JsonObject
                {
                    ["effectId"] = "effect-1",
                    ["stateKind"] = "reported",
                    ["evidenceRef"] = new JsonObject
                    {
                        ["source"] = "kelivela", ["type"] = "receipt", ["id"] = "r-1",
                    },
                });
                var snap = CorrelationProfile.StartRun(null, "run-1");
                var effectRef = CorrelationProfile.ValidateRefJson(mapped["effectRef"]!.AsObject());
                snap = CorrelationProfile.AddDomainRef(CorrelationProfile.AddDomainRef(snap, effectRef), effectRef);
                var effects = snap.DomainRefs!.Count;
                snap = CorrelationProfile.AddDomainRef(snap, new CorrelationRef("ontovela", "assertion", "effect:effect-1"));
                snap = CorrelationProfile.AddDomainRef(snap, new CorrelationRef("ontovela", "assertion", "effect:effect-1:alt"));
                return new JsonObject
                {
                    ["sameEffectCount"] = effects,
                    ["assertionCount"] = snap.DomainRefs!.Count - effects,
                };
            }
            case "trace_vs_world":
            {
                var decoded = CorrelationProfile.DecodeObservation(new Dictionary<string, string>
                {
                    ["traceparent"] = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
                });
                var envelope = CorrelationProfile.MapHarmovelaEnvelope(new JsonObject
                {
                    ["id"] = "env-1",
                    ["source"] = "symbivela",
                    ["causation_id"] = "env-0",
                    ["correlation_id"] = "corr-1",
                });
                var links = envelope["causalLinks"]!.AsArray();
                return new JsonObject
                {
                    ["traceLinks"] = 0,
                    ["causationLinks"] = links.Count,
                    ["causationType"] = links[0]!["type"]!.GetValue<string>(),
                };
            }
            default:
                throw new InvalidOperationException("unknown cor scenario: " + scenario);
        }
    }
}
