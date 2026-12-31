using System.Diagnostics;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class LifecycleOtelTests
{
    private sealed class ToolThenDoneModel : IModel
    {
        private int _calls;

        public Response Generate(Request request)
        {
            _calls++;
            Thread.Sleep(2);
            if (_calls == 1)
            {
                return new Response
                {
                    Message = Message.Assistant("", new[]
                    {
                        new ToolCall
                        {
                            Id = "call-1",
                            Name = "echo",
                            Arguments = new JsonObject { ["secret"] = "argument-secret" },
                        },
                    }),
                };
            }
            return new Response { Message = Message.Assistant("final-secret-output") };
        }
    }

    private sealed class AllowPolicy : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action) => Decision.Allow("ok");
    }

    private sealed class DenyPolicy : IPolicyHook
    {
        public Decision Authorize(Praxo.Core.Action action) => Decision.Deny("blocked");
    }

    private sealed class RecordingSink : IEventSink
    {
        public List<Event> Events { get; } = new();

        public void Emit(Event @event) => Events.Add(@event);
    }

    private static Agent BuildAgent(IModel model, IPolicyHook policy, ILifecycleObserver? observer)
    {
        var registry = new ToolRegistry();
        registry.Register(new FuncTool("echo", "echo", _ =>
        {
            Thread.Sleep(2);
            return JsonValue.Create("tool-result-secret");
        }));
        var options = new AgentOptions(model)
        {
            Tools = registry,
            Policy = policy,
            Scope = ToolScope.Named(new[] { "echo" }),
            Lifecycle = observer,
        };
        return new Agent(options);
    }

    private static JsonObject ParseRequest(OtelHttpRequest request)
        => Json.Parse(request.Body)!.AsObject();

    private static List<JsonObject> Spans(IEnumerable<OtelHttpRequest> requests)
    {
        var spans = new List<JsonObject>();
        foreach (var request in requests)
        {
            if (!request.Url.EndsWith("/v1/traces", StringComparison.Ordinal))
            {
                continue;
            }
            var payload = ParseRequest(request);
            foreach (var resource in Json.Array(payload["resourceSpans"]))
            {
                foreach (var scope in Json.Array(resource!["scopeSpans"]))
                {
                    foreach (var span in Json.Array(scope!["spans"]))
                    {
                        spans.Add(span!.AsObject());
                    }
                }
            }
        }
        return spans;
    }

    private static List<JsonObject> Metrics(IEnumerable<OtelHttpRequest> requests)
    {
        var metrics = new List<JsonObject>();
        foreach (var request in requests)
        {
            if (!request.Url.EndsWith("/v1/metrics", StringComparison.Ordinal))
            {
                continue;
            }
            var payload = ParseRequest(request);
            foreach (var resource in Json.Array(payload["resourceMetrics"]))
            {
                foreach (var scope in Json.Array(resource!["scopeMetrics"]))
                {
                    foreach (var metric in Json.Array(scope!["metrics"]))
                    {
                        metrics.Add(metric!.AsObject());
                    }
                }
            }
        }
        return metrics;
    }

    private static Dictionary<string, string> Attributes(JsonObject span)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var item in Json.Array(span["attributes"]))
        {
            result[item!["key"]!.GetValue<string>()] =
                item["value"]!["stringValue"]!.GetValue<string>();
        }
        return result;
    }

    private static void TestCoreLifecycleHooks()
    {
        var events = new List<LifecycleEvent>();
        var observer = new LifecycleObserverFunc(events.Add);
        var agent = BuildAgent(new ToolThenDoneModel(), new AllowPolicy(), observer);
        var result = agent.Run(new Session("session-1"), "go");
        Check(result.RunId.Length > 0, "lifecycle run result");
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var item in events)
        {
            var key = $"{item.Kind}:{item.Phase}:{item.Outcome}";
            counts[key] = counts.GetValueOrDefault(key) + 1;
        }
        foreach (var key in new[]
        {
            "run:start:", "run:end:completed",
            "policy:start:", "policy:end:completed",
            "modelAction:start:", "modelAction:end:completed",
            "modelAttempt:start:", "modelAttempt:end:completed",
            "toolAction:start:", "toolAction:end:completed",
            "toolAttempt:start:", "toolAttempt:end:completed",
        })
        {
            Check(counts.GetValueOrDefault(key) > 0, $"missing lifecycle event {key}");
        }
        Check(events.All(item => item.RunId != "" && item.RootRunId != "" && item.SessionId == "session-1"),
            "lifecycle correlation fields");
        Check(events.Where(item => item.Kind == "run").All(item => item.AttemptId == ""),
            "run events omit attempt id");
        var modelAction = events.First(item => item.Kind == "modelAction").ActionId;
        var toolAction = events.First(item => item.Kind == "toolAction").ActionId;
        var policyActions = events.Where(item => item.Kind == "policy").Select(item => item.ActionId).ToHashSet();
        Check(policyActions.Contains(modelAction) && policyActions.Contains(toolAction),
            "policy action identity matches logical action");

        var deniedEvents = new List<LifecycleEvent>();
        var deniedAgent = BuildAgent(
            new ToolThenDoneModel(), new DenyPolicy(), new LifecycleObserverFunc(deniedEvents.Add));
        var denied = false;
        try
        {
            deniedAgent.Run(new Session("session-1"), "go");
        }
        catch (PraxoException error) when (error.Code == "AGENT_POLICY_DENIED")
        {
            denied = true;
        }
        Check(denied, "policy denial result");
        var deniedEnd = deniedEvents.Single(item => item.Kind == "run" && item.Phase == "end");
        Check(deniedEnd.Outcome == "policy-denied" && deniedEnd.Error?.Code == "AGENT_POLICY_DENIED",
            "policy denial lifecycle outcome");
        Check(deniedEnd.Error?.Category == "governance" && deniedEnd.Error.Operation == "policy.authorize",
            "policy denial error class");
    }

    private static void TestOtelTopologyDurationsPrivacyAndMetrics()
    {
        var memory = new OtelInMemoryTransport();
        var options = new OtelLifecycleOptions
        {
            Endpoint = "http://otel.test/v1/traces",
            MetricsEndpoint = "http://otel.test/v1/metrics",
            ServiceName = "praxo-test",
        };
        using var observer = new OtelLifecycle(options, memory);
        var agent = BuildAgent(new ToolThenDoneModel(), new AllowPolicy(), observer);
        agent.Run(new Session("session-1"), "secret-prompt");
        Check(observer.Flush(TimeSpan.FromSeconds(5)), "lifecycle flush");
        var spans = Spans(memory.Requests);
        var byName = spans.GroupBy(span => span["name"]!.GetValue<string>())
            .ToDictionary(group => group.Key, group => group.ToList(), StringComparer.Ordinal);
        foreach (var name in new[]
        {
            "agent.run", "policy.evaluate", "model.generate", "model.attempt",
            "tool.invoke", "tool.attempt",
        })
        {
            Check(byName.ContainsKey(name), $"missing lifecycle span {name}");
        }
        var run = byName["agent.run"][0];
        var modelAction = byName["model.generate"][0];
        var modelAttempt = byName["model.attempt"][0];
        var toolAction = byName["tool.invoke"][0];
        var toolAttempt = byName["tool.attempt"][0];
        Check(modelAction["parentSpanId"]!.GetValue<string>() == run["spanId"]!.GetValue<string>(),
            "model action parent");
        Check(modelAttempt["parentSpanId"]!.GetValue<string>() == modelAction["spanId"]!.GetValue<string>(),
            "model attempt parent");
        Check(toolAction["parentSpanId"]!.GetValue<string>() == run["spanId"]!.GetValue<string>(),
            "tool action parent");
        Check(toolAttempt["parentSpanId"]!.GetValue<string>() == toolAction["spanId"]!.GetValue<string>(),
            "tool attempt parent");
        Check(modelAttempt["traceId"]!.GetValue<string>() == run["traceId"]!.GetValue<string>(),
            "child trace identity");
        foreach (var span in spans)
        {
            Check(span["traceId"]!.GetValue<string>().Length == 32
                && span["spanId"]!.GetValue<string>().Length == 16,
                "span id shape");
            var start = long.Parse(span["startTimeUnixNano"]!.GetValue<string>());
            var end = long.Parse(span["endTimeUnixNano"]!.GetValue<string>());
            Check(start > 0 && end >= start, "span timestamps");
            var attrs = Attributes(span);
            foreach (var key in new[]
            {
                "praxo.session.id", "praxo.run.id", "praxo.root_run.id",
                "praxo.action.id", "praxo.attempt.id",
            })
            {
                Check(!attrs.ContainsKey(key), $"default privacy leaked {key}");
            }
            foreach (var value in attrs.Values)
            {
                Check(!value.Contains("secret", StringComparison.Ordinal), "secret leaked in lifecycle span");
            }
        }
        var runAttributes = Attributes(run);
        Check(runAttributes["praxo.lifecycle.kind"] == "run"
            && runAttributes["praxo.lifecycle.mode"] == "lifecycle-v1"
            && runAttributes["praxo.outcome"] == "completed",
            "run lifecycle attributes");
        Check(run["status"]!["code"]!.GetValue<int>() == 1, "completed status ok");
        var metrics = Metrics(memory.Requests);
        var names = metrics.Select(metric => metric["name"]!.GetValue<string>()).ToHashSet();
        foreach (var name in new[]
        {
            "praxo.execution.runs", "praxo.execution.run.duration", "praxo.execution.attempts",
        })
        {
            Check(names.Contains(name), $"missing lifecycle metric {name}");
        }
        Check(!names.Contains("praxo.execution.failures"), "lifecycle mode recorded legacy failure metric");
        foreach (var metric in metrics)
        {
            var dataPoints = metric["sum"] != null
                ? Json.Array(metric["sum"]!["dataPoints"])
                : Json.Array(metric["histogram"]!["dataPoints"]);
            foreach (var point in dataPoints)
            {
                foreach (var item in Json.Array(point!["attributes"]))
                {
                    var key = item!["key"]!.GetValue<string>();
                    Check(key is "outcome" or "kind" or "code" or "category" or "operation",
                        $"unbounded lifecycle metric label {key}");
                }
            }
        }
    }

    private static void TestCorrelationOptInDenialAndLinks()
    {
        var deniedMemory = new OtelInMemoryTransport();
        using (var denied = new OtelLifecycle(new OtelLifecycleOptions
        {
            Endpoint = "http://otel.test/v1/traces",
            IncludeCorrelationIds = true,
            EnableMetrics = false,
        }, deniedMemory))
        {
            var deniedAgent = BuildAgent(new ToolThenDoneModel(), new DenyPolicy(), denied);
            var failed = false;
            try
            {
                deniedAgent.Run(new Session("session-1"), "go");
            }
            catch (PraxoException error) when (error.Code == "AGENT_POLICY_DENIED")
            {
                failed = true;
            }
            Check(failed, "policy denied run");
            Check(denied.Flush(TimeSpan.FromSeconds(5)), "denied flush");
        }
        var spans = Spans(deniedMemory.Requests);
        var run = spans.Single(span => span["name"]!.GetValue<string>() == "agent.run");
        var attrs = Attributes(run);
        Check(attrs["praxo.outcome"] == "policy-denied"
            && attrs["praxo.run.id"] != ""
            && attrs["praxo.session.id"] == "session-1",
            "correlation opt-in policy denial run attrs");
        Check(run["status"]!["code"]!.GetValue<int>() == 0, "policy denial status unset");
        var policySpans = spans.Where(span => span["name"]!.GetValue<string>() == "policy.evaluate").ToList();
        Check(policySpans.Count > 0, "policy spans present");
        Check(policySpans.All(span =>
            Attributes(span)["praxo.outcome"] == "policy-denied"
            && Attributes(span)["praxo.error.code"] == "AGENT_POLICY_DENIED"),
            "policy denial span attributes");

        var remoteTrace = "0102030405060708090a0b0c0d0e0f10";
        var remoteSpan = "0102030405060708";
        var linkMemory = new OtelInMemoryTransport();
        using (var linked = new OtelLifecycle(new OtelLifecycleOptions
        {
            Endpoint = "http://otel.test/v1/traces",
            TraceParent = $"00-{remoteTrace}-{remoteSpan}-01",
            TraceState = "vendor=value",
            Links = _ => new[] { new OtelSpanLink(remoteTrace, remoteSpan, true) },
            EnableMetrics = false,
        }, linkMemory))
        {
            var agent = BuildAgent(new ToolThenDoneModel(), new AllowPolicy(), linked);
            agent.Run(new Session("session-1"), "go");
            Check(linked.Flush(TimeSpan.FromSeconds(5)), "linked flush");
        }
        var linkedSpans = Spans(linkMemory.Requests);
        var linkedRun = linkedSpans.Single(span => span["name"]!.GetValue<string>() == "agent.run");
        Check(linkedRun["traceId"]!.GetValue<string>() == remoteTrace
            && linkedRun["parentSpanId"]!.GetValue<string>() == remoteSpan,
            "incoming traceparent parent");
        Check(linkedRun["traceState"]!.GetValue<string>() == "vendor=value", "incoming tracestate");
        Check(linkedRun["links"]!.AsArray().Count == 1
            && linkedRun["links"]![0]!["spanId"]!.GetValue<string>() == remoteSpan,
            "explicit span link");
    }

    private static void TestPropagatorAndLegacyDedup()
    {
        var propagator = new OtelW3CPropagator();
        var headers = propagator.Inject(new OtelTraceContext
        {
            TraceId = "0102030405060708090a0b0c0d0e0f10",
            SpanId = "0102030405060708",
            Flags = "01",
            TraceState = "vendor=value",
        });
        Check(headers["traceparent"] == "00-0102030405060708090a0b0c0d0e0f10-0102030405060708-01"
            && headers["tracestate"] == "vendor=value"
            && !headers.ContainsKey("baggage"),
            "w3c inject");
        var extracted = propagator.Extract(new Dictionary<string, string>
        {
            ["Traceparent"] = headers["traceparent"],
            ["tracestate"] = headers["tracestate"],
            ["baggage"] = "tenant=secret",
        });
        Check(extracted != null && extracted.TraceId == "0102030405060708090a0b0c0d0e0f10"
            && extracted.SpanId == "0102030405060708" && extracted.TraceState == "vendor=value",
            "w3c extract ignores baggage");
        var rejected = false;
        try
        {
            propagator.Extract(new Dictionary<string, string>
            {
                ["traceparent"] = "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01",
            });
        }
        catch (PraxoException error) when (error.Code == "OTEL_INVALID_TRACEPARENT")
        {
            rejected = true;
        }
        Check(rejected, "w3c uppercase rejected");
        var missing = propagator.Extract(new Dictionary<string, string> { ["baggage"] = "x=1" });
        Check(missing == null, "w3c missing traceparent");

        var sink = new RecordingSink();
        var dedup = new OtelLegacyProjectionDedup(sink);
        var duplicate = new Event("tool.call", "s1").WithRun("run-1")
            .WithData(new JsonObject { ["name"] = "echo" });
        dedup.Emit(duplicate);
        dedup.Emit(duplicate);
        Check(sink.Events.Count == 1, "legacy event projection dedup");
        var covered = new RecordingSink();
        var skip = new OtelLegacyProjectionDedup(covered, skipLifecycleCoveredEvents: true);
        skip.Emit(new Event("run.started", "s1"));
        skip.Emit(new Event("run.completed", "s1"));
        skip.Emit(new Event("run.failed", "s1"));
        skip.Emit(new Event("tool.call", "s1"));
        skip.Emit(new Event("tool.interrupt", "s1"));
        Check(covered.Events.Count == 1 && covered.Events[0].Type == "tool.interrupt",
            "legacy lifecycle-covered event suppression");
    }

    private static void TestNonBlockingExport()
    {
        using var release = new ManualResetEventSlim(false);
        var reached = new ManualResetEventSlim(false);
        var transport = new OtelTransport(_ =>
        {
            reached.Set();
            release.Wait(TimeSpan.FromSeconds(2));
            return new OtelHttpResponse { StatusCode = 200 };
        });
        using var observer = new OtelLifecycle(new OtelLifecycleOptions
        {
            Endpoint = "http://otel.test/v1/traces",
            EnableMetrics = false,
        }, transport);
        var options = new AgentOptions(new LegacyModel())
        {
            Policy = new AllowPolicy(),
            Scope = ToolScope.None(),
            Lifecycle = observer,
        };
        var stopwatch = Stopwatch.StartNew();
        new Agent(options).Run(new Session("session-1"), "go");
        stopwatch.Stop();
        Check(stopwatch.Elapsed < TimeSpan.FromSeconds(1), "non-blocking lifecycle export");
        Check(reached.Wait(TimeSpan.FromSeconds(2)), "background export started");
        release.Set();
        Check(observer.Flush(TimeSpan.FromSeconds(5)), "background export eventually flushed");
    }

    private sealed class LegacyModel : IModel
    {
        public Response Generate(Request request) => new()
        {
            Message = Message.Assistant("done"),
        };
    }

    private static void Check(bool condition, string detail)
    {
        if (!condition)
        {
            throw new InvalidOperationException("lifecycle test: " + detail);
        }
    }

    public static int Run()
    {
        TestCoreLifecycleHooks();
        TestOtelTopologyDurationsPrivacyAndMetrics();
        TestCorrelationOptInDenialAndLinks();
        TestPropagatorAndLegacyDedup();
        TestNonBlockingExport();
        Console.WriteLine("lifecycle-v1 OTel tests passed");
        return 6;
    }
}
