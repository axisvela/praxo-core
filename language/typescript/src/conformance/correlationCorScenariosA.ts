import * as c from "../correlation";

export type Data = Record<string, any>;

export function code(fn: () => unknown): string {
  try {
    fn();
  } catch (error) {
    if (error instanceof c.CorrelationError) return error.code;
    throw error;
  }
  return "ok";
}

export function concurrentRuns(data: Data): Data {
  const runs: string[] = [];
  const actions: string[] = [];
  const attempts: string[] = [];
  const sessions: string[] = [];
  for (const row of data.runs as Data[]) {
    const snap = c.startRun(null, row.id, row.session);
    const action = c.startAction(snap, row.action);
    const attempt = c.startAttempt(action, row.attempt);
    runs.push(String(attempt.runId));
    actions.push(String(attempt.actionId));
    attempts.push(String(attempt.attemptId));
    sessions.push(String(attempt.sessionId));
  }
  return {
    runIds: runs,
    actionIds: actions,
    attemptIds: attempts,
    sessions,
    distinct:
      new Set(runs).size === runs.length &&
      new Set(attempts).size === attempts.length,
  };
}

export function sameAction(): Data {
  let snap = c.startRun(null, "run-1");
  let action = c.startAction(snap, "action-1");
  let first = c.startAttempt(action, "att-1");
  first = c.addCausalLink(first, {
    type: "evaluated-by",
    target: {
      source: "aegivela",
      type: "policyEvaluation",
      id: "eval-1",
    },
  });
  let second = c.startAttempt(first, "att-2");
  second = c.addCausalLink(second, {
    type: "evaluated-by",
    target: {
      source: "aegivela",
      type: "policyEvaluation",
      id: "eval-2",
    },
  });
  return {
    actionId: second.actionId,
    attemptIds: [first.attemptId, second.attemptId],
    evaluationIds: (second.causalLinks ?? []).map(
      (link: any) => link.target.id
    ),
  };
}

export function delegationFanIn(data: Data): Data {
  const root = c.startRun(null, data.root);
  const children = (data.children as string[]).map((child) =>
    c.startRun(root, child)
  );
  let joined = root;
  for (const child of children) {
    joined = c.addCausalLink(joined, {
      type: "links-run",
      target: {
        source: "praxo-core",
        type: "run",
        id: child.runId,
      },
    });
  }
  return {
    parentRunIds: children.map((item) => item.parentRunId),
    rootRunIds: children.map((item) => item.rootRunId),
    joinTargets: (joined.causalLinks ?? []).map(
      (link: any) => link.target.id
    ),
  };
}

export function workerRetryResume(): Data {
  const parent = c.validateSnapshot({
    runId: "run-parent",
    rootRunId: "run-parent",
    sessionId: "sess-1",
    scopeRef: {
      source: "host",
      type: "scope",
      id: "scope-1",
      verified: true,
    },
    attemptId: "attempt-old",
  });
  const encoded = c.encodeWorker(parent);
  const adopted = c.adoptWorkerContext(encoded, "run-worker");
  const attempt = c.startAttempt(
    c.startAction(adopted, "action-worker"),
    "att-worker"
  );
  const resumed = c.resumeRun(attempt, "run-worker-resumed", {
    source: "store",
    type: "checkpoint",
    id: "ckpt-w",
  });
  return {
    localRun: adopted.runId,
    localRoot: adopted.rootRunId,
    attemptIdPreserved: Object.prototype.hasOwnProperty.call(
      adopted,
      "attemptId"
    ),
    linkTypes: (adopted.causalLinks ?? []).map((link: any) => link.type),
    resumedRun: resumed.runId,
    resumedTypes: (resumed.causalLinks ?? []).map((link: any) => link.type),
    oldAttemptVisible: Object.prototype.hasOwnProperty.call(
      resumed,
      "attemptId"
    ),
  };
}

export function humanVsPolicy(): Data {
  let snap = c.startRun(null, "run-1");
  for (const link of [
    {
      type: "authorized-by",
      target: {
        source: "aegivela",
        type: "policyDecision",
        id: "dec-1",
      },
    },
    {
      type: "approved-by",
      target: {
        source: "symbivela",
        type: "approval",
        id: "appr-1",
      },
    },
    {
      type: "human-decided-by",
      target: {
        source: "symbivela",
        type: "humanDecision",
        id: "hd-1",
      },
    },
  ]) {
    snap = c.addCausalLink(snap, link as any);
  }
  return {
    linkTypes: (snap.causalLinks ?? []).map((link: any) => link.type),
    targetTypes: (snap.causalLinks ?? []).map(
      (link: any) => link.target.type
    ),
  };
}

export function effectUnknown(): Data {
  return {
    unknown: c.authorizeRetry({ effectCertainty: "unknown" }),
    reconciled: c.authorizeRetry({
      effectCertainty: "unknown",
      reconciled: true,
      effectConfirmedAbsent: true,
    }),
    committed: c.authorizeRetry({ effectCertainty: "committed" }),
  };
}

export function otelOff(): Data {
  const missing = code(() =>
    c.decodeObservation({ baggage: "tenant=secret" })
  );
  let snap = c.startRun(null, "run-1");
  snap = c.addCausalLink(snap, {
    type: "observes",
    target: { source: "kelivela", type: "receipt", id: "r-1" },
  });
  return {
    missingTrace: missing,
    linkCount: (snap.causalLinks ?? []).length,
    observationRequired: false,
  };
}

export function forgedIdentity(): Data {
  const unknown = code(() =>
    c.validateSnapshot({ runId: "run-1", tenantId: "forged" })
  );
  const missing = code(() =>
    c.decodeObservation({
      traceparent: "00-" + "0".repeat(32) + "-" + "1".repeat(16) + "-01",
    })
  );
  const ref = c.validateRef(
    {
      source: "host",
      type: "scope",
      id: "scope-1",
      verified: true,
    },
    null,
    true
  );
  const decoded = c.decodeObservation({
    traceparent:
      "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    baggage: "tenant=forged",
  }) as unknown as Record<string, unknown>;
  return {
    unknownField: unknown,
    forgedTrace: missing,
    verified: ref.verified,
    baggageDropped: !("baggage" in decoded),
  };
}

export function duplicateEvents(): Data {
  let snap = c.startRun(null, "run-1");
  const link = {
    type: "observes",
    target: { source: "kelivela", type: "receipt", id: "r-1" },
  };
  const ref = {
    source: "ontovela",
    type: "assertion",
    id: "a-1",
  };
  snap = c.addCausalLink(snap, link as any);
  snap = c.addCausalLink(snap, link as any);
  snap = c.addDomainRef(snap, ref);
  snap = c.addDomainRef(snap, ref);
  const duplicateLinks = (snap.causalLinks ?? []).length;
  const duplicateRefs = (snap.domainRefs ?? []).length;
  snap = c.addCausalLink(snap, {
    type: "observes",
    target: {
      source: "ontovela",
      type: "assertion",
      id: "a-late",
    },
  });
  return {
    duplicateLinks,
    duplicateRefs,
    afterLateLink: (snap.causalLinks ?? []).length,
  };
}

export function kelivelaCancel(): Data {
  const mapped = c.mapOntovelaEffect({
    effectId: "effect-1",
    stateKind: "inferred",
    effectCertainty: "unknown",
    evidenceRef: {
      source: "kelivela",
      type: "receipt",
      id: "rcpt-1",
    },
    cancelRequested: true,
    cleanupConfirmed: false,
  });
  return {
    stateKind: mapped.stateKind,
    effectType: (mapped.effectRef as any).type,
    reportedStopped: Boolean(mapped.cleanupConfirmed ?? false),
  };
}

