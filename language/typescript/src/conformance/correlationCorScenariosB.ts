import * as c from "../correlation";
import {
  code,
  concurrentRuns,
  delegationFanIn,
  duplicateEvents,
  effectUnknown,
  forgedIdentity,
  humanVsPolicy,
  kelivelaCancel,
  otelOff,
  sameAction,
  workerRetryResume,
} from "./correlationCorScenariosA";
import type { Data } from "./correlationCorScenariosA";

export function crossLanguageModel(): Data {
  const first = { runId: "run-1", rootRunId: "run-1", sessionId: "s-1" };
  const second = { sessionId: "s-1", rootRunId: "run-1", runId: "run-1" };
  const canonicalSame =
    c.canonicalJson(c.validateSnapshot(first)) ===
    c.canonicalJson(c.validateSnapshot(second));
  const projectionSame =
    c.canonicalJson(c.project(first)) === c.canonicalJson(c.project(second));
  return {
    canonicalStable: canonicalSame,
    projectionStable: projectionSame,
    nativeParityClaimed: false,
  };
}

export function samplingUnknown(): Data {
  const unsampled = c.decodeObservation({
    traceparent:
      "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00",
  });
  const sampled = c.decodeObservation({
    traceparent:
      "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
  });
  const retry = c.authorizeRetry({ effectCertainty: "unknown" });
  return {
    unsampledTraceValid:
      unsampled.traceId === "0123456789abcdef0123456789abcdef",
    sampled: [unsampled.sampled, sampled.sampled],
    unknownRetryAllow: retry.allowRetry,
  };
}

export function otlpPayload(): Data {
  return {
    status: "not-run-in-core-model",
    requires: "adapter lifecycle OTLP collector harness",
  };
}

export function missingContext(): Data {
  const observation = code(() => c.decodeObservation({}));
  const worker = code(() =>
    c.decodeWorker('{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}')
  );
  return { observation, worker };
}

export function identitySeparation(): Data {
  const first = c.mapEidovelaContext(
    {
      issuer: "https://idp-a.example",
      namespace: "ns-a",
      subjectRef: { id: "agent-1" },
    },
    "v3"
  ) as any;
  const second = c.mapEidovelaContext(
    {
      issuer: "https://idp-b.example",
      namespace: "ns-b",
      subjectRef: { id: "agent-1" },
    },
    "v3"
  ) as any;
  return {
    distinct: first.principalRef.id !== second.principalRef.id,
    issuers: [first.issuer, second.issuer],
  };
}

export function epochChange(): Data {
  const first = c.mapRef("nomivela", "registryAgent", {
    id: "agent-1",
    version: "epoch-1",
  });
  const second = c.mapRef("nomivela", "registryAgent", {
    id: "agent-1",
    version: "epoch-2",
  });
  const snap = c.startRun(null, "run-1");
  const action = c.startAction(snap, "action-1");
  const attempts = [
    c.startAttempt(action, "att-1").attemptId,
    c.startAttempt(c.startAttempt(action, "att-1"), "att-2").attemptId,
  ];
  return {
    distinctEpochRefs: Number(c.refKey(first as any) !== c.refKey(second as any)),
    attempts,
  };
}

export function nomivelaEvidence(): Data {
  let snap = c.startRun(null, "run-1");
  const one = c.mapNomivelaEvidence({
    source: "registry-a",
    correlationId: "c-1",
  });
  const two = c.mapNomivelaEvidence({
    source: "registry-b",
    correlationId: "c-1",
  });
  snap = c.addDomainRef(c.addDomainRef(snap, one), two);
  const distinct = (snap.domainRefs ?? []).length;
  snap = c.addDomainRef(snap, one);
  return {
    distinctFacts: distinct,
    redeliveryCount: (snap.domainRefs ?? []).length - 1,
  };
}

export function eidovelaProfiles(): Data {
  const v3 = c.mapEidovelaContext(
    {
      issuer: "idp",
      namespace: "ns-1",
      subjectRef: { id: "user-1" },
    },
    "v3"
  ) as any;
  const v2 = c.mapEidovelaContext(
    {
      issuer: "idp",
      subjectRef: { id: "user-1" },
      tenant_id: "legacy",
    },
    "v2"
  ) as any;
  const rejected = code(() =>
    c.mapEidovelaContext(
      {
        issuer: "idp",
        namespace: "ns-1",
        tenant_id: "legacy",
        subjectRef: { id: "user-1" },
      },
      "v3"
    )
  );
  return {
    v3Namespace: v3.namespace,
    v2Namespace: v2.namespace,
    v2RawTenant: v2.rawTenantClaim,
    v3LegacyRejected: rejected,
  };
}

export function ontovelaTwinAgent(): Data {
  const twin = c.mapRef("ontovela", "twin", { id: "agent-1" });
  const agent = c.mapRef("nomivela", "registryAgent", { id: "agent-1" });
  const observed = code(() =>
    c.mapOntovelaAssertion({
      id: "assert-1",
      source: "unverified",
      stateKind: "observed",
      sourceVerified: false,
      sourceClass: "independent-observer",
      evidenceRef: {
        source: "kelivela",
        type: "receipt",
        id: "r-1",
      },
    })
  );
  return {
    refsDistinct: c.refKey(twin as any) !== c.refKey(agent as any),
    unauthorizedObserved: observed,
  };
}

export function bitemporalVersions(): Data {
  let snap = c.startRun(null, "run-1");
  const one = {
    source: "aegivela",
    type: "policyDecision",
    id: "dec-1",
    version: "1",
  };
  const two = {
    source: "aegivela",
    type: "policyDecision",
    id: "dec-1",
    version: "2",
  };
  snap = c.addDomainRef(c.addDomainRef(snap, one), two);
  const refs = (snap.domainRefs ?? []) as any[];
  return {
    distinctVersions: refs.length,
    versions: refs.map((item) => item.version),
  };
}

export function approvalStateChange(): Data {
  let snap = c.startRun(null, "run-1");
  snap = c.addCausalLink(snap, {
    type: "approved-by",
    target: {
      source: "symbivela",
      type: "approval",
      id: "appr-1",
    },
  });
  const stale = c.mapOntovelaAssertion({
    id: "assert-1",
    source: "sensor",
    stateKind: "observed",
    basisStatus: "stale",
    sourceVerified: true,
    sourceClass: "independent-observer",
    evidenceRef: {
      source: "kelivela",
      type: "receipt",
      id: "r-1",
    },
  });
  snap = c.addCausalLink(snap, {
    type: "evaluated-by",
    target: {
      source: "aegivela",
      type: "policyEvaluation",
      id: "eval-2",
    },
  });
  return {
    basisStatus: stale.basisStatus,
    linkTypes: (snap.causalLinks ?? []).map((link: any) => link.type),
  };
}

export function stateKindEffect(): Data {
  const mapped = c.mapOntovelaEffect({
    effectId: "effect-1",
    stateKind: "simulated",
    evidenceRef: {
      source: "kelivela",
      type: "receipt",
      id: "r-1",
    },
  });
  const retry = c.authorizeRetry({ effectCertainty: "unknown" });
  return {
    stateKind: mapped.stateKind,
    effectType: (mapped.effectRef as any).type,
    unknownRetryAllow: retry.allowRetry,
  };
}

export function worldIngest(): Data {
  const mapped = c.mapOntovelaEffect({
    effectId: "effect-1",
    stateKind: "reported",
    evidenceRef: {
      source: "kelivela",
      type: "receipt",
      id: "r-1",
    },
  });
  let snap = c.startRun(null, "run-1");
  snap = c.addDomainRef(snap, mapped.effectRef as any);
  snap = c.addDomainRef(snap, mapped.effectRef as any);
  const effects = (snap.domainRefs ?? []).length;
  snap = c.addDomainRef(snap, {
    source: "ontovela",
    type: "assertion",
    id: "effect:effect-1",
  });
  snap = c.addDomainRef(snap, {
    source: "ontovela",
    type: "assertion",
    id: "effect:effect-1:alt",
  });
  return {
    sameEffectCount: effects,
    assertionCount: (snap.domainRefs ?? []).length - effects,
  };
}

export function traceVsWorld(): Data {
  const decoded: any = c.decodeObservation({
    traceparent:
      "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
  });
  const envelope = c.mapHarmovelaEnvelope({
    id: "env-1",
    source: "symbivela",
    causation_id: "env-0",
    correlation_id: "corr-1",
  }) as any;
  return {
    traceLinks: (decoded.causalLinks ?? []).length,
    causationLinks: envelope.causalLinks.length,
    causationType: envelope.causalLinks[0].type,
  };
}


export const COR_SCENARIOS: Record<string, (data: Data) => Data> = {
  concurrent_runs: concurrentRuns,
  same_action: sameAction,
  delegation_fan_in: delegationFanIn,
  worker_retry_resume: workerRetryResume,
  human_vs_policy: humanVsPolicy,
  effect_unknown: effectUnknown,
  otel_off: otelOff,
  forged_identity: forgedIdentity,
  duplicate_events: duplicateEvents,
  kelivela_cancel: kelivelaCancel,
  cross_language_model: crossLanguageModel,
  sampling_unknown: samplingUnknown,
  otlp_payload: otlpPayload,
  missing_context: missingContext,
  identity_separation: identitySeparation,
  epoch_change: epochChange,
  nomivela_evidence: nomivelaEvidence,
  eidovela_profiles: eidovelaProfiles,
  ontovela_twin_agent: ontovelaTwinAgent,
  bitemporal_versions: bitemporalVersions,
  approval_state_change: approvalStateChange,
  state_kind_effect: stateKindEffect,
  world_ingest: worldIngest,
  trace_vs_world: traceVsWorld,
};

