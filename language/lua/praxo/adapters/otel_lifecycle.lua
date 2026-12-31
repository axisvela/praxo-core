local json = require("praxo.json")
local errors = require("praxo.errors")
local http = require("praxo.adapters.http")
local propagation = require("praxo.adapters.otel_propagation")
local lifecycle = require("praxo.lifecycle")
local M = {}
local names = {
  run = "agent.run", policy = "policy.evaluate",
  modelAction = "model.generate", modelAttempt = "model.attempt",
  toolAction = "tool.invoke", toolAttempt = "tool.attempt",
}
local outcomes = {}
for _, name in ipairs(lifecycle.OUTCOMES) do outcomes[name] = true end
local correlation = {
  session_id = "session", run_id = "run", root_run_id = "root_run",
  parent_run_id = "parent_run", action_id = "action", attempt_id = "attempt",
}
local function attr(key, value) return { key = key, value = { stringValue = tostring(value) } } end
local function span_key(event, kind, action, attempt)
  kind = kind or event.kind
  action, attempt = action or event.action_id or "", attempt or event.attempt_id or ""
  if kind == "run" then action, attempt = "", "" end
  if kind == "modelAction" or kind == "toolAction" then attempt = "" end
  return json.encode({ kind, event.run_id or "", action, attempt })
end
local function random_id(words)
  while true do
    local value = ""
    for _ = 1, words do value = value .. string.format("%08x", math.random(0, 0x7fffffff)) end
    if not value:match("^0+$") then return value end
  end
end
local function payload(kind, service, entries)
  if kind == "spans" then
    return { resourceSpans = { {
      resource = { attributes = { attr("service.name", service) } },
      scopeSpans = { { scope = { name = "praxo-core" }, spans = entries } },
    } } }
  end
  return { resourceMetrics = { {
    resource = { attributes = { attr("service.name", service) } },
    scopeMetrics = { { scope = { name = "praxo-core" }, metrics = entries } },
  } } }
end
local function metric(name, unit, labels, at, duration)
  local attributes = {}
  for key, value in pairs(labels) do attributes[#attributes + 1] = attr(key, value) end
  local point = { attributes = attributes, startTimeUnixNano = tostring(at), timeUnixNano = tostring(at) }
  local result = { name = name, unit = unit }
  if duration then
    point.count, point.sum = "1", duration
    result.histogram = { dataPoints = { point }, aggregationTemporality = 2 }
  else
    point.asInt = "1"
    result.sum = { dataPoints = { point }, aggregationTemporality = 2, isMonotonic = true }
  end
  return result
end

function M.new(options)
  options = options or {}
  if options.mode and options.mode ~= "lifecycle-v1" then error("otel: mode must be lifecycle-v1") end
  local max_pending = options.max_pending or 1024
  if type(max_pending) ~= "number" or not math.tointeger(max_pending) or max_pending < 1 then
    error("otel: invalid max_pending")
  end
  local endpoint = options.endpoint or "http://127.0.0.1:4318/v1/traces"
  local metrics_endpoint = options.metrics_endpoint or "http://127.0.0.1:4318/v1/metrics"
  local service = options.service_name or "praxo-core"
  local headers = {}
  if options.traceparent then headers.traceparent = options.traceparent end
  if options.tracestate then headers.tracestate = options.tracestate end
  local incoming = propagation.extract(headers)
  local active, queue, dropped = {}, {}, 0
  local flushing = false
  local function enqueue(url, value)
    if #queue >= max_pending then dropped = dropped + 1; return end
    queue[#queue + 1] = { url = url, body = json.encode(value) }
  end
  local function links_for(event)
    if type(options.links) ~= "function" then return {} end
    local ok, entries = pcall(options.links, event)
    if not ok or type(entries) ~= "table" then return {} end
    local links = {}
    for _, entry in ipairs(entries) do
      local valid, context = pcall(function()
        return propagation.extract(entry.traceparent and entry or propagation.inject(entry))
      end)
      if valid and context then
        local link = { traceId = context.traceId, spanId = context.spanId,
          flags = tonumber(context.flags, 16) & 1 }
        if context.tracestate ~= json.null then link.traceState = context.tracestate end
        links[#links + 1] = link
      end
    end
    return links
  end
  local function start(event)
    local key = span_key(event)
    if active[key] then return end
    local parents = {
      modelAttempt = { "modelAction" }, toolAttempt = { "toolAction" },
      policy = { "modelAction", "toolAction", "run" },
      modelAction = { "run" }, toolAction = { "run" },
    }
    local parent
    for _, kind in ipairs(parents[event.kind] or {}) do
      local candidate = active[span_key(event, kind, event.action_id, "")]
      if candidate then parent = candidate; break end
    end
    local context = event.kind == "run" and incoming or nil
    local attributes = { attr("praxo.lifecycle.kind", event.kind), attr("praxo.lifecycle.mode", "lifecycle-v1") }
    if options.include_correlation_ids == true then
      for field, label in pairs(correlation) do
        if event[field] and event[field] ~= "" then
          attributes[#attributes + 1] = attr("praxo." .. label .. ".id", event[field])
        end
      end
    end
    local span = {
      traceId = parent and parent.traceId or context and context.traceId or random_id(4),
      spanId = random_id(2), name = names[event.kind], kind = 1,
      flags = parent and parent.flags or context and (tonumber(context.flags, 16) & 1) or 1,
      startTimeUnixNano = tostring(event.at), attributes = attributes,
    }
    local parent_id = parent and parent.spanId or context and context.spanId
    if parent_id then span.parentSpanId = parent_id end
    local state = parent and parent.traceState or context and context.tracestate
    if state and state ~= json.null then span.traceState = state end
    local links = links_for(event)
    if #links > 0 then span.links = links end
    active[key] = span
  end
  local function finish(event)
    local key = span_key(event)
    local span = active[key]
    if not span then return end
    active[key] = nil
    local outcome = outcomes[event.outcome] and event.outcome or "unknown"
    local start_at = tonumber(span.startTimeUnixNano)
    local end_at = math.max(start_at, event.at)
    span.endTimeUnixNano = tostring(end_at)
    span.attributes[#span.attributes + 1] = attr("praxo.outcome", outcome)
    local labels = { outcome = outcome }
    local bounded
    if event.error then
      bounded = lifecycle.classify({ _praxo_error = true, code = event.error.code }, event.kind)
      for name, value in pairs(bounded) do
        span.attributes[#span.attributes + 1] = attr("praxo.error." .. name, value)
        labels[name] = value
      end
    end
    span.status = { code = outcome == "completed" and 1 or 0 }
    if outcome == "failed" or outcome == "timeout" or outcome == "cancelled" then
      span.status = { code = 2, message = bounded and bounded.code
        or outcome == "timeout" and "AGENT_DEADLINE_EXCEEDED"
        or outcome == "cancelled" and "AGENT_CANCELLED" or "EXECUTION_FAILED" }
    end
    enqueue(endpoint, payload("spans", service, { span }))
    if options.metrics_enabled == false then return end
    if event.kind == "run" then
      enqueue(metrics_endpoint, payload("metrics", service, {
        metric("praxo.execution.runs", "{run}", labels, end_at),
        metric("praxo.execution.run.duration", "s", labels, end_at, (end_at - start_at) / 1000000000),
      }))
    elseif event.kind == "modelAttempt" or event.kind == "toolAttempt" then
      enqueue(metrics_endpoint, payload("metrics", service, {
        metric("praxo.execution.attempts", "{attempt}", { kind = event.kind, outcome = outcome }, end_at),
      }))
    end
  end
  local function flush()
    if flushing then error("otel: flush is already active") end
    flushing = true
    local ok, result = pcall(function()
      local sent = 0
      while #queue > 0 do
        local request = queue[1]
        local response
        if options.transport then
          response = options.transport(request.url, request.body, { ["content-type"] = "application/json" })
        else
          local body, success, status = http.request({
            url = request.url, body = request.body, capture_status = true,
            headers = { { "content-type", "application/json" } },
          })
          response = { status = success and status or 0, body = body }
        end
        local status = tonumber(response.status) or 0
        if status < 200 or status >= 300 then
          errors.raise("OTEL_HTTP", "otel: HTTP " .. status .. ": " .. tostring(response.body or ""):sub(1, 512))
        end
        table.remove(queue, 1)
        sent = sent + 1
      end
      return sent
    end)
    flushing = false
    if not ok then error(result, 0) end
    return result
  end
  return {
    observe_lifecycle = function(event)
      pcall(function()
        if not names[event.kind] then return end
        if event.phase == "start" then start(event) elseif event.phase == "end" then finish(event) end
      end)
    end,
    flush = flush,
    pending = function() return #queue end,
    dropped = function() return dropped end,
    active_count = function() local count = 0; for _ in pairs(active) do count = count + 1 end; return count end,
  }
end

return M
