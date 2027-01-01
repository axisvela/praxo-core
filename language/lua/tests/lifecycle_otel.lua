package.path = "language/lua/?.lua;language/lua/?/init.lua;./?.lua;" .. package.path
local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local models = require("praxo.models")
local json = require("praxo.json")
local errors = require("praxo.errors")
local lifecycle = require("praxo.lifecycle")
local otel = require("praxo.adapters.otel_lifecycle")
local propagation = require("praxo.adapters.otel_propagation")
local checks = 0
local function check(value, message)
  checks = checks + 1
  assert(value, "lua lifecycle: " .. message)
end
local function attrs(span)
  local out = {}
  for _, entry in ipairs(span.attributes) do out[entry.key] = entry.value.stringValue end
  return out
end
local function fixture(settings)
  settings = settings or {}
  local requests, events, spans, metrics = {}, {}, {}, {}
  local status = 200
  local sink = otel.new({
    include_correlation_ids = settings.ids,
    max_pending = settings.max_pending,
    transport = function(url, body, headers)
      check(headers["content-type"] == "application/json", "content type")
      requests[#requests + 1] = body
      local payload = json.parse(body)
      for _, resource in ipairs(payload.resourceSpans or {}) do
        for _, span in ipairs(resource.scopeSpans[1].spans) do spans[#spans + 1] = span end
      end
      for _, resource in ipairs(payload.resourceMetrics or {}) do
        for _, metric in ipairs(resource.scopeMetrics[1].metrics) do metrics[#metrics + 1] = metric end
      end
      return { status = status, body = string.rep("x", 2048) }
    end,
  })
  local calls, effects, clock = 0, 0, 100000000000
  local options = candidate.options({
    generate = function()
      calls = calls + 1
      if settings.failure then errors.raise(settings.failure, "provider-private") end
      if settings.retry and calls == 1 then error("retry-private") end
      local tool_calls = {}
      if calls == (settings.retry and 2 or 1) and not settings.no_tools then
        for index = 1, settings.tools or 1 do
          tool_calls[#tool_calls + 1] = { id = "private-" .. index, name = "echo", arguments = { text = "argument-private" } }
        end
      end
      return models.response({ message = models.message_assistant("result-private", tool_calls) })
    end,
  })
  options.tools = agent.tool_registry()
  agent.register_tool(options.tools, agent.func_tool("echo", "echo", function()
    effects = effects + 1
    return "tool-private"
  end))
  options.allowed_tools = { "echo" }
  local policies = 0
  options.policy = function(action)
    if action.kind == "tool.invoke" then policies = policies + 1 end
    return { allowed = not settings.deny or action.kind ~= "tool.invoke" or policies < settings.deny }
  end
  options.lifecycle_clock = function() clock = clock + 1000000; return clock end
  options.lifecycle = function(event) events[#events + 1] = event; sink.observe_lifecycle(event) end
  if settings.retry then
    options.model_middleware = { function(kind, request, callback, next_call)
      local ok, result = pcall(next_call, kind, request, callback)
      if ok then return result end
      return next_call(kind, request, callback)
    end }
  end
  if settings.batch then
    options.batch_invoke = function(entries)
      local values = {}
      for _, entry in ipairs(entries) do values[#values + 1] = entry.tool.invoke(entry.call.arguments) end
      return values
    end
  end
  return {
    options = options, sink = sink, events = events, requests = requests, spans = spans, metrics = metrics,
    effects = function() return effects end, status = function(value) status = value end,
    run = function(legacy)
      return (legacy and agent.run_agent or candidate.run)(options, models.session({ id = "session-private" }), "prompt-private")
    end,
  }
end

for _, legacy in ipairs({ false, true }) do
  local test = fixture()
  local result = test.run(legacy)
  check(result.output == "result-private" and test.effects() == 1, "real execution")
  check(#test.requests == 0 and test.sink.pending() > 0, "nonblocking observation")
  test.sink.flush()
  local by_id, groups, starts, ends = {}, {}, 0, 0
  for _, event in ipairs(test.events) do
    if event.phase == "start" then starts = starts + 1 else ends = ends + 1 end
    check(event.run_id == result.run_id and event.root_run_id == result.run_id, "correlation")
  end
  check(starts == ends and starts == #test.spans, "balanced spans")
  for _, span in ipairs(test.spans) do
    by_id[span.spanId] = span
    groups[span.name] = (groups[span.name] or 0) + 1
    check(#span.traceId == 32 and #span.spanId == 16, "id shapes")
    check(tonumber(span.endTimeUnixNano) >= tonumber(span.startTimeUnixNano), "timestamps")
    check(span.status.code == 1, "success status")
  end
  check(groups["agent.run"] == 1 and groups["policy.evaluate"] == 3, "run/policy spans")
  check(groups["model.generate"] == 2 and groups["model.attempt"] == 2, "model spans")
  check(groups["tool.invoke"] == 1 and groups["tool.attempt"] == 1, "tool spans")
  for _, span in ipairs(test.spans) do
    if span.parentSpanId then
      local parent = by_id[span.parentSpanId]
      check(parent and parent.traceId == span.traceId, "parent trace")
      if span.name == "policy.evaluate" then
        check(parent.name == "model.generate" or parent.name == "tool.invoke", "policy topology")
      end
    end
  end
  check(#test.metrics == 5, "lifecycle metrics")
  for _, metric in ipairs(test.metrics) do
    for key in pairs(attrs((metric.sum or metric.histogram).dataPoints[1])) do
      check(key == "outcome" or key == "kind", "bounded metric labels")
    end
  end
  check(not table.concat(test.requests):find("private", 1, true), "default privacy")
  check(test.sink.active_count() == 0 and lifecycle.current() == nil, "context cleanup")
end
local retry = fixture({ retry = true, ids = true, batch = true, tools = 2 })
retry.run()
retry.sink.flush()
local attempts, parents = 0, {}
for _, span in ipairs(retry.spans) do
  if span.name == "model.attempt" then attempts = attempts + 1; parents[span.parentSpanId] = true end
  check(attrs(span)["praxo.run.id"] ~= nil, "identifier opt-in")
end
local count = 0; for _ in pairs(parents) do count = count + 1 end
check(attempts == 3 and count == 2 and retry.effects() == 2, "retry and batch")
local denied = fixture({ batch = true, tools = 2, deny = 2 })
local ok, value = pcall(denied.run)
check(not ok and errors.code(value) == "AGENT_POLICY_DENIED", "policy denial")
denied.sink.flush()
local actions = 0
for _, span in ipairs(denied.spans) do
  check(span.name ~= "tool.attempt", "no denied attempts")
  if span.name == "tool.invoke" then actions = actions + 1; check(attrs(span)["praxo.outcome"] == "policy-denied", "denial outcome") end
end
check(actions == 2 and denied.effects() == 0 and denied.sink.active_count() == 0, "prepared action closure")
for code, outcome in pairs({ AGENT_MODEL_FAILED = "failed", AGENT_CANCELLED = "cancelled", AGENT_DEADLINE_EXCEEDED = "timeout" }) do
  local test = fixture({ failure = code })
  ok, value = pcall(test.run)
  check(not ok and errors.code(value) == code, "primary failure")
  test.sink.flush()
  for _, span in ipairs(test.spans) do
    if span.name == "agent.run" then check(attrs(span)["praxo.outcome"] == outcome and span.status.code == 2, "failure status") end
  end
end
local failure = fixture()
failure.run()
local pending = failure.sink.pending()
failure.status(503)
ok, value = pcall(failure.sink.flush)
check(not ok and errors.code(value) == "OTEL_HTTP" and failure.sink.pending() == pending, "failed export retained")
failure.status(200)
check(failure.sink.flush() == pending, "explicit export retry")
local bounded = fixture({ max_pending = 1 })
bounded.run()
check(bounded.sink.pending() == 1 and bounded.sink.dropped() > 0, "bounded queue")
local isolated = fixture()
isolated.options.lifecycle = function() error("observer unavailable") end
check(isolated.run().output == "result-private", "observer isolation")
local context = propagation.extract({
  Traceparent = "00-" .. string.rep("a", 32) .. "-" .. string.rep("b", 16) .. "-00",
  Tracestate = "vendor=state", baggage = "secret-private",
})
check(propagation.inject(context).baggage == nil and context.flags == "00", "W3C baggage exclusion")
check(not pcall(propagation.extract, { traceparent = "invalid" }), "strict traceparent")
check(not pcall(propagation.extract, { traceparent = propagation.inject(context).traceparent, tracestate = "x=a,x=b" }), "strict tracestate")
local exported = {}
local linked = otel.new({
  traceparent = propagation.inject(context).traceparent,
  tracestate = "vendor=state", include_correlation_ids = true,
  links = function() return { context, { traceparent = "bad" } } end,
  transport = function(_, body)
    exported[#exported + 1] = json.parse(body)
    return { status = 200 }
  end,
})
linked.observe_lifecycle({
  kind = "run", phase = "start", run_id = "opaque-run",
  root_run_id = "opaque-root", session_id = "opaque-session", at = 100000000000,
})
linked.observe_lifecycle({
  kind = "run", phase = "end", run_id = "opaque-run", at = 102000000000,
  outcome = "completed",
})
linked.flush()
local span = exported[1].resourceSpans[1].scopeSpans[1].spans[1]
check(span.traceId == context.traceId and span.parentSpanId == context.spanId, "incoming parent")
check(span.flags == 0 and span.traceState == "vendor=state", "incoming flags and state")
check(#span.links == 1 and span.links[1].spanId == context.spanId, "validated links")
check(span.startTimeUnixNano == "100000000000" and span.endTimeUnixNano == "102000000000", "exact timestamps")
check(exported[2].resourceMetrics[1].scopeMetrics[1].metrics[2].histogram.dataPoints[1].sum == 2, "duration seconds")
local skipped = fixture()
skipped.options.interrupt_on = { "echo" }
skipped.options.on_interrupt_decision = function() return { action = models.INTERRUPT_RESPOND, response = "approved" } end
skipped.run()
skipped.sink.flush()
check(skipped.effects() == 0, "HITL response has zero effects")
for _, item in ipairs(skipped.spans) do check(item.name ~= "tool.attempt", "HITL response has no attempt") end
local callback_failure = fixture({ batch = true, tools = 2 })
callback_failure.options.batch_invoke = function() error("batch-private") end
check(not pcall(callback_failure.run), "batch error preserved")
callback_failure.sink.flush()
check(callback_failure.sink.active_count() == 0, "batch error closes all spans")
for _, item in ipairs(callback_failure.spans) do
  if item.name == "tool.attempt" then check(attrs(item)["praxo.outcome"] == "failed", "batch attempt failure") end
end
local cancelled = fixture()
local cancellation_checks = 0
cancelled.options.cancellation = function()
  cancellation_checks = cancellation_checks + 1
  return cancellation_checks > 1
end
ok, value = pcall(cancelled.run)
check(not ok and errors.code(value) == "AGENT_CANCELLED", "callback cancellation")
cancelled.sink.flush()
check(cancelled.effects() == 0 and cancelled.sink.active_count() == 0, "cancelled effects and closure")
local first, second = fixture({ no_tools = true }), fixture({ no_tools = true })
second.options.lifecycle = first.options.lifecycle
local original_generate = first.options.model.generate
first.options.model.generate = function(request)
  coroutine.yield("provider paused")
  return original_generate(request)
end
local worker = coroutine.create(first.run)
local resumed, marker = coroutine.resume(worker)
check(resumed and marker == "provider paused", "first coroutine suspended")
check(second.run().output == "result-private", "second coroutine runs independently")
resumed, value = coroutine.resume(worker)
check(resumed and value.output == "result-private" and coroutine.status(worker) == "dead", "first coroutine resumed")
first.sink.flush()
local roots = {}
for _, item in ipairs(first.spans) do if item.name == "agent.run" then roots[item.traceId] = true end end
count = 0; for _ in pairs(roots) do count = count + 1 end
check(count == 2 and lifecycle.current() == nil and first.sink.active_count() == 0, "coroutine-local run scopes")
print("lua lifecycle OTLP tests passed (" .. checks .. " assertions)")
return true
