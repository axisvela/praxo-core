local errors = require("praxo.errors")
local json = require("praxo.json")
local C = require("praxo.correlation")

local function resolve_root()
  for _, prefix in ipairs({ "", "../../" }) do
    local path = prefix .. "spec/contract-0.5.0/cor.json"
    local handle = io.open(path, "rb")
    if handle ~= nil then
      handle:close()
      return prefix .. "spec/contract-0.5.0"
    end
  end
  return "spec/contract-0.5.0"
end

local ROOT = resolve_root()

local function check(condition, message)
  if not condition then error(message, 0) end
end

local function read_file(path)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("*a")
  handle:close()
  return data
end

local function expect_code(fun)
  local ok, result = pcall(fun)
  if ok then return "ok" end
  return errors.code(result) ~= "" and errors.code(result) or tostring(result)
end

local function ref(source, rtype, id, verified)
  return { source = source, type = rtype, id = id, verified = verified }
end

local function link(ltype, source, target_type, target_id)
  return {
    type = ltype,
    target = { source = source, type = target_type, id = target_id },
  }
end

local function arr(...)
  return json.array({ ... })
end

local function scenario(name, data)
  if name == "concurrent_runs" then
    local runs, actions, attempts, sessions = {}, {}, {}, {}
    for _, row in ipairs(data.runs) do
      local snap = C.start_run(nil, row.id, row.session)
      local action = C.start_action(snap, row.action)
      local attempt = C.start_attempt(action, row.attempt)
      runs[#runs + 1] = attempt.runId
      actions[#actions + 1] = attempt.actionId
      attempts[#attempts + 1] = attempt.attemptId
      sessions[#sessions + 1] = attempt.sessionId
    end
    local seen_run, seen_attempt, distinct = {}, {}, true
    for _, id in ipairs(runs) do
      if seen_run[id] then distinct = false end
      seen_run[id] = true
    end
    for _, id in ipairs(attempts) do
      if seen_attempt[id] then distinct = false end
      seen_attempt[id] = true
    end
    return {
      runIds = runs, actionIds = actions, attemptIds = attempts,
      sessions = sessions, distinct = distinct,
    }
  elseif name == "same_action" then
    local snap = C.start_run(nil, "run-1")
    local action = C.start_action(snap, "action-1")
    local first = C.start_attempt(action, "att-1")
    first = C.add_causal_link(first, link("evaluated-by", "aegivela", "policyEvaluation", "eval-1"))
    local second = C.start_attempt(first, "att-2")
    second = C.add_causal_link(second, link("evaluated-by", "aegivela", "policyEvaluation", "eval-2"))
    local evaluations = {}
    for _, item in ipairs(second.causalLinks) do
      evaluations[#evaluations + 1] = item.target.id
    end
    return {
      actionId = second.actionId,
      attemptIds = { first.attemptId, second.attemptId },
      evaluationIds = evaluations,
    }
  elseif name == "delegation_fan_in" then
    local root = C.start_run(nil, data.root)
    local children, parent_ids, root_ids = {}, {}, {}
    for _, child_id in ipairs(data.children) do
      local child = C.start_run(root, child_id)
      children[#children + 1] = child
      parent_ids[#parent_ids + 1] = child.parentRunId
      root_ids[#root_ids + 1] = child.rootRunId
    end
    local joined = root
    for _, child in ipairs(children) do
      joined = C.add_causal_link(joined, link("links-run", "praxo-core", "run", child.runId))
    end
    local targets = {}
    for _, item in ipairs(joined.causalLinks) do
      targets[#targets + 1] = item.target.id
    end
    return { parentRunIds = parent_ids, rootRunIds = root_ids, joinTargets = targets }
  elseif name == "worker_retry_resume" then
    local parent = C.validate_snapshot({
      runId = "run-parent", rootRunId = "run-parent", sessionId = "sess-1",
      scopeRef = ref("host", "scope", "scope-1", true),
      attemptId = "attempt-old",
    })
    local encoded = C.encode_worker(parent)
    local adopted = C.adopt_worker_context(encoded, "run-worker")
    local action = C.start_action(adopted, "action-worker")
    local attempt = C.start_attempt(action, "att-worker")
    local resumed = C.resume_run(attempt, "run-worker-resumed",
      ref("store", "checkpoint", "ckpt-w", false))
    local link_types, resumed_types = {}, {}
    for _, item in ipairs(adopted.causalLinks) do link_types[#link_types + 1] = item.type end
    for _, item in ipairs(resumed.causalLinks) do resumed_types[#resumed_types + 1] = item.type end
    return {
      localRun = adopted.runId,
      localRoot = adopted.rootRunId,
      attemptIdPreserved = adopted.attemptId ~= nil,
      linkTypes = link_types,
      resumedRun = resumed.runId,
      resumedTypes = resumed_types,
      oldAttemptVisible = resumed.attemptId ~= nil,
    }
  elseif name == "human_vs_policy" then
    local snap = C.start_run(nil, "run-1")
    for _, item in ipairs({
      link("authorized-by", "aegivela", "policyDecision", "dec-1"),
      link("approved-by", "symbivela", "approval", "appr-1"),
      link("human-decided-by", "symbivela", "humanDecision", "hd-1"),
    }) do
      snap = C.add_causal_link(snap, item)
    end
    local link_types, target_types = {}, {}
    for _, item in ipairs(snap.causalLinks) do
      link_types[#link_types + 1] = item.type
      target_types[#target_types + 1] = item.target.type
    end
    return { linkTypes = link_types, targetTypes = target_types }
  elseif name == "effect_unknown" then
    return {
      unknown = C.authorize_retry({ effectCertainty = "unknown" }),
      reconciled = C.authorize_retry({
        effectCertainty = "unknown", reconciled = true,
        effectConfirmedAbsent = true,
      }),
      committed = C.authorize_retry({ effectCertainty = "committed" }),
    }
  elseif name == "otel_off" then
    local missing = expect_code(function()
      C.decode_observation({ baggage = "tenant=secret" })
    end)
    local snap = C.start_run(nil, "run-1")
    snap = C.add_causal_link(snap, link("observes", "kelivela", "receipt", "r-1"))
    return {
      missingTrace = missing,
      linkCount = #snap.causalLinks,
      observationRequired = false,
    }
  elseif name == "forged_identity" then
    local unknown = expect_code(function()
      C.validate_snapshot({ runId = "run-1", tenantId = "forged" })
    end)
    local forged = expect_code(function()
      C.decode_observation({
        traceparent = "00-" .. string.rep("0", 32) .. "-" .. string.rep("1", 16) .. "-01",
      })
    end)
    local checked = C.validate_ref({
      source = "host", type = "scope", id = "scope-1", verified = true,
    }, nil, true)
    local decoded = C.decode_observation({
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
      baggage = "tenant=forged",
    })
    return {
      unknownField = unknown,
      forgedTrace = forged,
      verified = checked.verified,
      baggageDropped = decoded.baggage == nil,
    }
  elseif name == "duplicate_events" then
    local snap = C.start_run(nil, "run-1")
    local item = link("observes", "kelivela", "receipt", "r-1")
    local domain_ref = ref("ontovela", "assertion", "a-1", false)
    snap = C.add_causal_link(snap, item)
    snap = C.add_causal_link(snap, item)
    snap = C.add_domain_ref(snap, domain_ref)
    snap = C.add_domain_ref(snap, domain_ref)
    local duplicate_links = #snap.causalLinks
    local duplicate_refs = #snap.domainRefs
    snap = C.add_causal_link(snap, link("observes", "ontovela", "assertion", "a-late"))
    return {
      duplicateLinks = duplicate_links,
      duplicateRefs = duplicate_refs,
      afterLateLink = #snap.causalLinks,
    }
  elseif name == "kelivela_cancel" then
    local mapped = C.map_ontovela_effect({
      effectId = "effect-1",
      stateKind = "inferred",
      effectCertainty = "unknown",
      evidenceRef = ref("kelivela", "receipt", "rcpt-1", false),
      cancelRequested = true,
      cleanupConfirmed = false,
    })
    return {
      stateKind = mapped.stateKind,
      effectType = mapped.effectRef.type,
      reportedStopped = mapped.cleanupConfirmed == true,
    }
  elseif name == "cross_language_model" then
    local first = { runId = "run-1", rootRunId = "run-1", sessionId = "s-1" }
    local second = { sessionId = "s-1", rootRunId = "run-1", runId = "run-1" }
    local canonical = C.canonical_json(C.validate_snapshot(first))
      == C.canonical_json(C.validate_snapshot(second))
    local projection = json.equals(C.project(first), C.project(second))
    return {
      canonicalStable = canonical,
      projectionStable = projection,
      nativeParityClaimed = false,
    }
  elseif name == "sampling_unknown" then
    local unsampled = C.decode_observation({
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00",
    })
    local sampled = C.decode_observation({
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    })
    local retry = C.authorize_retry({ effectCertainty = "unknown" })
    return {
      unsampledTraceValid = unsampled.traceId == "0123456789abcdef0123456789abcdef",
      sampled = { unsampled.sampled, sampled.sampled },
      unknownRetryAllow = retry.allowRetry,
    }
  elseif name == "otlp_payload" then
    return {
      status = "not-run-in-core-model",
      requires = "adapter lifecycle OTLP collector harness",
    }
  elseif name == "missing_context" then
    local observation = expect_code(function() C.decode_observation({}) end)
    local worker = expect_code(function()
      C.decode_worker('{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}')
    end)
    return { observation = observation, worker = worker }
  elseif name == "identity_separation" then
    local first = C.map_eidovela_context({
      issuer = "https://idp-a.example", namespace = "ns-a",
      subjectRef = { id = "agent-1" },
    }, "v3")
    local second = C.map_eidovela_context({
      issuer = "https://idp-b.example", namespace = "ns-b",
      subjectRef = { id = "agent-1" },
    }, "v3")
    return {
      distinct = first.principalRef.id ~= second.principalRef.id,
      issuers = { first.issuer, second.issuer },
    }
  elseif name == "epoch_change" then
    local first = C.map_ref("nomivela", "registryAgent", { id = "agent-1", version = "epoch-1" })
    local second = C.map_ref("nomivela", "registryAgent", { id = "agent-1", version = "epoch-2" })
    local snap = C.start_run(nil, "run-1")
    local action = C.start_action(snap, "action-1")
    local att1 = C.start_attempt(action, "att-1")
    local att2 = C.start_attempt(C.start_attempt(action, "att-1"), "att-2")
    return {
      distinctEpochRefs = (first.version ~= second.version) and 1 or 0,
      attempts = { att1.attemptId, att2.attemptId },
    }
  elseif name == "nomivela_evidence" then
    local snap = C.start_run(nil, "run-1")
    local one = C.map_nomivela_evidence({ source = "registry-a", correlationId = "c-1" })
    local two = C.map_nomivela_evidence({ source = "registry-b", correlationId = "c-1" })
    snap = C.add_domain_ref(C.add_domain_ref(snap, one), two)
    local distinct = #snap.domainRefs
    snap = C.add_domain_ref(snap, one)
    return { distinctFacts = distinct, redeliveryCount = #snap.domainRefs - 1 }
  elseif name == "eidovela_profiles" then
    local v3 = C.map_eidovela_context({
      issuer = "idp", namespace = "ns-1", subjectRef = { id = "user-1" },
    }, "v3")
    local v2 = C.map_eidovela_context({
      issuer = "idp", subjectRef = { id = "user-1" }, tenant_id = "legacy",
    }, "v2")
    local rejected = expect_code(function()
      C.map_eidovela_context({
        issuer = "idp", namespace = "ns-1", tenant_id = "legacy",
        subjectRef = { id = "user-1" },
      }, "v3")
    end)
    return {
      v3Namespace = v3.namespace,
      v2Namespace = v2.namespace,
      v2RawTenant = v2.rawTenantClaim,
      v3LegacyRejected = rejected,
    }
  elseif name == "ontovela_twin_agent" then
    local twin = C.map_ref("ontovela", "twin", { id = "agent-1" })
    local agent = C.map_ref("nomivela", "registryAgent", { id = "agent-1" })
    local observed = expect_code(function()
      C.map_ontovela_assertion({
        id = "assert-1", source = "unverified", stateKind = "observed",
        sourceVerified = false, sourceClass = "independent-observer",
        evidenceRef = ref("kelivela", "receipt", "r-1", false),
      })
    end)
    return {
      refsDistinct = twin.source ~= agent.source or twin.type ~= agent.type,
      unauthorizedObserved = observed,
    }
  elseif name == "bitemporal_versions" then
    local snap = C.start_run(nil, "run-1")
    local one = { source = "aegivela", type = "policyDecision", id = "dec-1", version = "1" }
    local two = { source = "aegivela", type = "policyDecision", id = "dec-1", version = "2" }
    snap = C.add_domain_ref(C.add_domain_ref(snap, one), two)
    local versions = {}
    for _, item in ipairs(snap.domainRefs) do versions[#versions + 1] = item.version end
    return { distinctVersions = #snap.domainRefs, versions = versions }
  elseif name == "approval_state_change" then
    local snap = C.start_run(nil, "run-1")
    snap = C.add_causal_link(snap, link("approved-by", "symbivela", "approval", "appr-1"))
    local stale = C.map_ontovela_assertion({
      id = "assert-1", source = "sensor", stateKind = "observed",
      basisStatus = "stale", sourceVerified = true,
      sourceClass = "independent-observer",
      evidenceRef = ref("kelivela", "receipt", "r-1", false),
    })
    snap = C.add_causal_link(snap, link("evaluated-by", "aegivela", "policyEvaluation", "eval-2"))
    local link_types = {}
    for _, item in ipairs(snap.causalLinks) do link_types[#link_types + 1] = item.type end
    return { basisStatus = stale.basisStatus, linkTypes = link_types }
  elseif name == "state_kind_effect" then
    local mapped = C.map_ontovela_effect({
      effectId = "effect-1", stateKind = "simulated",
      evidenceRef = ref("kelivela", "receipt", "r-1", false),
    })
    local retry = C.authorize_retry({ effectCertainty = "unknown" })
    return {
      stateKind = mapped.stateKind,
      effectType = mapped.effectRef.type,
      unknownRetryAllow = retry.allowRetry,
    }
  elseif name == "world_ingest" then
    local mapped = C.map_ontovela_effect({
      effectId = "effect-1", stateKind = "reported",
      evidenceRef = ref("kelivela", "receipt", "r-1", false),
    })
    local snap = C.start_run(nil, "run-1")
    snap = C.add_domain_ref(snap, mapped.effectRef)
    snap = C.add_domain_ref(snap, mapped.effectRef)
    local effects = #snap.domainRefs
    snap = C.add_domain_ref(snap, ref("ontovela", "assertion", "effect:effect-1", false))
    snap = C.add_domain_ref(snap, ref("ontovela", "assertion", "effect:effect-1:alt", false))
    return {
      sameEffectCount = effects,
      assertionCount = #snap.domainRefs - effects,
    }
  elseif name == "trace_vs_world" then
    local decoded = C.decode_observation({
      traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    })
    local envelope = C.map_harmovela_envelope({
      id = "env-1", source = "symbivela",
      causation_id = "env-0", correlation_id = "corr-1",
    })
    return {
      traceLinks = decoded.causalLinks ~= nil and #decoded.causalLinks or 0,
      causationLinks = #envelope.causalLinks,
      causationType = envelope.causalLinks[1].type,
    }
  end
  error("unknown cor scenario: " .. tostring(name), 0)
end

local fixture = json.parse(read_file(ROOT .. "/cor.json"))
check(fixture.specVersion == "0.5.0", "cor specVersion")
check(#fixture.cases == 24, "lua 24 cor scenarios")
for _, case in ipairs(fixture.cases) do
  local actual = scenario(case.scenario, case.input or {})
  if not json.equals(actual, case.expect) then
    error("cor " .. tostring(case.id) .. " expected "
      .. json.encode(case.expect) .. " got " .. json.encode(actual), 0)
  end
end
