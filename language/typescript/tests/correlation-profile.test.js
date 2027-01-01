const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const praxo = require("../dist");
const {
  runCorDirectory,
  runDirectory,
  runFixture,
} = require("../dist/conformance/correlation");
const { runCorFixture } = require("../dist/conformance/correlationCor");
const contract = path.resolve(__dirname, "../../../spec/contract-0.5.0");

test("old correlation exports remain available", () => {
  assert.equal(praxo.currentCorrelation(), undefined);
  const value = { runId: "run-1", rootRunId: "run-1", parentRunId: "", sessionId: "s-1" };
  assert.equal(value.runId, "run-1");
});

test("all native correlation vectors and COR scenarios pass", () => {
  assert.equal(runDirectory(contract), 56);
  assert.equal(runCorDirectory(contract), 24);
});

test("snapshot validation errors use bounded codes", () => {
  assert.throws(
    () => praxo.validateSnapshot({ runId: "run-1", tenantId: "tenant" }),
    (error) =>
      error instanceof praxo.CorrelationError &&
      error.code === "AGENT_CORRELATION_INVALID"
  );
  assert.throws(
    () =>
      praxo.resolveContext(
        { runId: "run-1", rootRunId: "run-1" },
        { runId: "run-2", rootRunId: "run-2" }
      ),
    (error) =>
      error instanceof praxo.CorrelationError &&
      error.code === "AGENT_CORRELATION_CONFLICT"
  );
});

test("transitions projection and retry authorization behave natively", () => {
  const root = praxo.startRun(null, "run-root", "session-1", {
    scopeRef: {
      source: "host",
      type: "scope",
      id: "scope-1",
      verified: true,
    },
  });
  const child = praxo.startRun(root, "run-child");
  assert.equal(child.parentRunId, "run-root");
  assert.equal(child.rootRunId, "run-root");
  const action = praxo.startAction(child, "action-1");
  const attempt = praxo.startAttempt(action, "attempt-1");
  assert.equal(attempt.attemptId, "attempt-1");
  const linked = praxo.addCausalLink(
    attempt,
    {
      type: "authorized-by",
      target: {
        source: "aegivela",
        type: "policyDecision",
        id: "dec-1",
        verified: true,
      },
    },
    true
  );
  assert.equal(linked.causalLinks[0].target.verified, false);
  const projected = praxo.project(linked, { includeScopeRef: true });
  assert.equal(projected.specVersion, "0.5.0");
  assert.equal(projected.scopeRef.verified, undefined);
  assert.equal(
    praxo.authorizeRetry({ effectCertainty: "unknown" }).allowRetry,
    false
  );
  const resumed = praxo.resumeRun(root, "run-resumed", {
    source: "store",
    type: "checkpoint",
    id: "ckpt-1",
  });
  assert.deepEqual(
    resumed.causalLinks.map((link) => link.type),
    ["resume-of", "resume-of"]
  );
  assert.equal(resumed.scopeRef, undefined);
});

test("W3C propagation worker and MCP context adoption", () => {
  const headers = praxo.encodeObservation({
    traceId: "0123456789abcdef0123456789abcdef",
    spanId: "0123456789abcdef",
    flags: "01",
    tracestate: "vendor=value",
  });
  const decoded = praxo.decodeObservation({
    ...headers,
    baggage: "tenant=secret",
  });
  assert.equal(decoded.sampled, true);
  assert.equal(decoded.tracestate, "vendor=value");
  assert.equal("baggage" in decoded, false);
  assert.throws(
    () =>
      praxo.validateTraceparent(
        "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"
      ),
    praxo.CorrelationError
  );
  const snapshot = praxo.startRun(null, "run-parent", "s-1");
  const worker = praxo.encodeWorker(snapshot);
  const adopted = praxo.adoptWorkerContext(
    worker,
    "run-local",
    "s-local",
    {
      source: "host",
      type: "scope",
      id: "scope-local",
      verified: true,
    }
  );
  assert.equal(adopted.runId, "run-local");
  assert.equal(adopted.rootRunId, "run-local");
  assert.equal(adopted.scopeRef.verified, true);
  assert.equal(adopted.causalLinks[0].type, "links-run");
  const meta = praxo.encodeMcpMeta(snapshot);
  assert.equal(praxo.decodeMcpMeta(meta).runId, "run-parent");
  let seen;
  praxo.withSnapshot(snapshot, () => {
    seen = praxo.currentSnapshot();
  });
  assert.equal(seen.runId, "run-parent");
  assert.equal(praxo.currentSnapshot(), undefined);
});

test("product mappings preserve authority separation", () => {
  const first = praxo.mapEidovelaContext(
    {
      issuer: "https://idp-a.example",
      namespace: "ns-a",
      subjectRef: { id: "agent-1" },
    },
    "v3"
  );
  const second = praxo.mapEidovelaContext(
    {
      issuer: "https://idp-b.example",
      namespace: "ns-b",
      subjectRef: { id: "agent-1" },
    },
    "v3"
  );
  assert.notEqual(first.principalRef.id, second.principalRef.id);
  assert.throws(
    () =>
      praxo.mapEidovelaContext(
        {
          issuer: "idp",
          namespace: "ns",
          tenant_id: "legacy",
          subjectRef: "user-1",
        },
        "v3"
      ),
    praxo.CorrelationError
  );
  const effect = praxo.mapOntovelaEffect({
    effectId: "effect-1",
    stateKind: "simulated",
    evidenceRef: {
      source: "kelivela",
      type: "receipt",
      id: "rcpt-1",
      verified: true,
    },
  });
  assert.equal(effect.effectRef.type, "effect");
  assert.equal(effect.evidenceRef.verified, false);
  assert.equal(
    praxo.mapKelivelaRecord({ kind: "operation", id: "op-1" }).ref.type,
    "operation"
  );
});

test("newId is lowercase uuidv4 and fixtures reject mutations", () => {
  const value = praxo.newId();
  assert.match(
    value,
    /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
  );
  assert.notEqual(value, praxo.newId());
  const fixture = {
    specVersion: "0.5.0",
    cases: [
      {
        id: "case-1",
        op: "authorize_retry",
        input: { effectCertainty: "committed" },
        expect: {
          ok: true,
          result: { allowRetry: false, reason: "committed-effect" },
        },
      },
    ],
  };
  assert.equal(runFixture(fixture, "inline"), 1);
  fixture.cases[0].expect.result.allowRetry = true;
  assert.throws(() => runFixture(fixture, "inline"));
  assert.throws(() =>
    runCorFixture(
      {
        specVersion: "0.5.0",
        cases: [
          {
            id: "COR-X",
            scenario: "unknown",
            input: {},
            expect: {},
          },
        ],
      },
      "inline"
    )
  );
});
