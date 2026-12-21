using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Tests;

internal static class OtelSinkTests
{
    public static int Run()
    {
        var calls = new List<OtelHttpRequest>();
        OtelTransport capture = request =>
        {
            calls.Add(request);
            return new OtelHttpResponse { StatusCode = 200 };
        };
        var sink = new OtelSink(
            new OtelSinkOptions
            {
                Endpoint = "http://otel.test/v1/traces",
                ServiceName = "praxo-test",
                AllowedDataKeys = new List<string> { "name" },
                IncludeCorrelationIds = true,
            },
            capture);
        sink.Emit(Event());

        Check(calls.Count == 1, "otel single request");
        var request = calls[0];
        Check(request.Method == "POST", "otel method");
        Check(request.Url == "http://otel.test/v1/traces", "otel url");
        Check(
            request.Headers["content-type"] == "application/json",
            "otel content type");
        var payload = Json.Parse(request.Body)!;
        var resourceSpan = Json.Array(Json.Get(payload, "resourceSpans"))[0]!;
        var resource = Json.Get(resourceSpan, "resource")!;
        var resourceAttributes = Json.Get(resource, "attributes")!;
        Check(
            Json.GetString(resourceAttributes[0], "key") == "service.name",
            "otel service key");
        Check(
            Json.Get(Json.Get(resourceAttributes[0], "value")!, "stringValue")!
                .GetValue<string>() == "praxo-test",
            "otel service name");
        var scopeSpan = Json.Array(Json.Get(resourceSpan, "scopeSpans"))[0]!;
        var span = Json.Array(Json.Get(scopeSpan, "spans"))[0]!;
        Check(Json.GetString(span, "name") == "praxo.tool.call", "otel span name");
        Check(Json.GetString(span, "traceId")!.Length == 32, "otel trace id");
        Check(Json.GetString(span, "spanId")!.Length == 16, "otel span id");
        Check(Json.GetString(span, "startTimeUnixNano")
            == Json.GetString(span, "endTimeUnixNano"), "otel timestamps");
        var attributes = new Dictionary<string, string>();
        foreach (var item in Json.Array(Json.Get(span, "attributes")))
        {
            attributes[Json.GetString(item, "key")!] =
                Json.Get(Json.Get(item, "value")!, "stringValue")!.GetValue<string>();
        }
        Check(attributes["praxo.event.type"] == "tool.call", "otel event type");
        Check(attributes["praxo.session.id"] == "s1", "otel session");
        Check(attributes["praxo.run.id"] == "run-123", "otel run");
        Check(attributes["praxo.event.data.name"] == "echo", "otel allowed data");
        Check(!attributes.ContainsKey("praxo.event.data.secret"), "otel data excluded");

        var defaultCalls = new List<OtelHttpRequest>();
        var defaultSink = new OtelSink(
            new OtelSinkOptions { Endpoint = "http://otel.test/v1/traces" },
            request =>
            {
                defaultCalls.Add(request);
                return new OtelHttpResponse { StatusCode = 200 };
            });
        defaultSink.Emit(Event());
        var defaultPayload = Json.Parse(defaultCalls[0].Body)!;
        var defaultSpan = Json.Array(Json.Get(
            Json.Array(Json.Get(
                Json.Array(Json.Get(defaultPayload, "resourceSpans"))[0]!,
                "scopeSpans"))[0]!, "spans"))[0]!;
        foreach (var item in Json.Array(Json.Get(defaultSpan, "attributes")))
        {
            var key = Json.GetString(item, "key");
            Check(key != "praxo.session.id" && key != "praxo.run.id",
                "otel correlation ids omitted by default");
        }

        sink.Emit(Event());
        var second = Json.Parse(calls[1].Body)!;
        var secondResourceSpan = Json.Array(Json.Get(second, "resourceSpans"))[0]!;
        var secondScopeSpan = Json.Array(
            Json.Get(secondResourceSpan, "scopeSpans"))[0]!;
        var secondSpan = Json.Array(Json.Get(secondScopeSpan, "spans"))[0]!;
        Check(
            Json.GetString(span, "traceId") == Json.GetString(secondSpan, "traceId"),
            "otel deterministic trace");
        Check(
            Json.GetString(span, "spanId") == Json.GetString(secondSpan, "spanId"),
            "otel deterministic span");

        var failing = new OtelSink(
            new OtelSinkOptions { Endpoint = "http://otel.test/v1/traces" },
            _ => new OtelHttpResponse { StatusCode = 503, Body = "down" });
        try
        {
            failing.Emit(Event());
            throw new InvalidOperationException("expected non-2xx error");
        }
        catch (PraxoException error)
        {
            Check(error.Message.Contains("503"), "otel error status");
        }

        using var server = new RedirectTestServer();
        var redirectSink = new OtelSink(new OtelSinkOptions
        {
            Endpoint = server.RedirectUrl,
            Timeout = TimeSpan.FromSeconds(5),
        });
        var redirectRejected = false;
        try
        {
            redirectSink.Emit(Event());
        }
        catch (PraxoException error)
        {
            redirectRejected = error.Message.Contains("302", StringComparison.Ordinal);
        }
        Check(redirectRejected, "otel rejects redirect");
        Check(server.RedirectHits == 1, "otel redirect hit");
        Check(server.TargetHits == 0, "otel redirect target not called");

        var metricCalls = new List<OtelHttpRequest>();
        var metrics = new OtelMetrics(
            new OtelMetricsOptions
            {
                Endpoint = "http://otel.test/v1/metrics",
                ServiceName = "praxo-test",
            },
            request =>
            {
                metricCalls.Add(request);
                return new OtelHttpResponse { StatusCode = 200 };
            });
        metrics.RecordFailure(new Dictionary<string, string>
        {
            ["code"] = "AGENT_MAX_STEPS",
            ["category"] = "resource",
            ["operation"] = "run.execute",
        });
        Check(metricCalls.Count == 1, "metrics single request");
        Check(
            metricCalls[0].Url == "http://otel.test/v1/metrics",
            "metrics url");
        var metricPayload = Json.Parse(metricCalls[0].Body)!;
        var resourceMetric = Json.Array(
            Json.Get(metricPayload, "resourceMetrics"))[0]!;
        var metricResource = Json.Get(resourceMetric, "resource")!;
        Check(
            Json.GetString(
                Json.Array(Json.Get(metricResource, "attributes"))[0]!,
                "key") == "service.name",
            "metrics service key");
        var metricScope = Json.Array(
            Json.Get(resourceMetric, "scopeMetrics"))[0]!;
        var metric = Json.Array(Json.Get(metricScope, "metrics"))[0]!;
        Check(
            Json.GetString(metric, "name") == "praxo.execution.failures",
            "metrics name");
        var sum = Json.Get(metric, "sum")!;
        var point = Json.Array(Json.Get(sum, "dataPoints"))[0]!;
        var metricAttributes = new Dictionary<string, string>();
        foreach (var item in Json.Array(Json.Get(point, "attributes")))
        {
            metricAttributes[Json.GetString(item, "key")!] =
                Json.Get(Json.Get(item, "value")!, "stringValue")!
                    .GetValue<string>();
        }
        Check(
            metricAttributes.Count == 3
            && metricAttributes["code"] == "AGENT_MAX_STEPS"
            && metricAttributes["category"] == "resource"
            && metricAttributes["operation"] == "run.execute",
            "metrics bounded labels");
        Check(Json.GetString(point, "asInt") == "1", "metrics increment");
        Check(Json.GetBool(sum, "isMonotonic"), "metrics monotonic");

        var rejectedCalls = new List<OtelHttpRequest>();
        var rejectingMetrics = new OtelMetrics(
            new OtelMetricsOptions { Endpoint = "http://otel.test/v1/metrics" },
            request =>
            {
                rejectedCalls.Add(request);
                return new OtelHttpResponse { StatusCode = 200 };
            });
        var unboundedRejected = false;
        try
        {
            rejectingMetrics.RecordFailure(new Dictionary<string, string>
            {
                ["code"] = "AGENT_MAX_STEPS",
                ["category"] = "resource",
                ["operation"] = "run.execute",
                ["run_id"] = "run-123",
            });
        }
        catch (PraxoException ex) when (ex.Code == "AGENT_INVALID_OPTIONS")
        {
            unboundedRejected = true;
        }
        Check(unboundedRejected, "metrics unbounded labels rejected");
        Check(rejectedCalls.Count == 0, "metrics no request after rejection");

        var failingMetrics = new OtelMetrics(
            new OtelMetricsOptions { Endpoint = "http://otel.test/v1/metrics" },
            _ => new OtelHttpResponse { StatusCode = 503, Body = "down" });
        try
        {
            failingMetrics.RecordFailure(new Dictionary<string, string>
            {
                ["code"] = "AGENT_MAX_STEPS",
                ["category"] = "resource",
                ["operation"] = "run.execute",
            });
            throw new InvalidOperationException("expected metrics non-2xx error");
        }
        catch (PraxoException error)
        {
            Check(error.Message.Contains("503"), "metrics error status");
        }
        return 2;
    }

    private static Event Event()
    {
        var data = new JsonObject
        {
            ["name"] = "echo",
            ["secret"] = "hidden",
        };
        var item = new Event("tool.call", "s1").WithRun("run-123").WithData(data);
        item.At = "2026-11-10T07:00:00Z";
        return item;
    }

    private static void Check(bool condition, string detail)
    {
        if (!condition)
        {
            throw new InvalidOperationException(detail);
        }
    }
}
