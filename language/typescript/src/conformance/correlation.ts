import * as fs from "node:fs";
import * as path from "node:path";

import * as c from "../correlation";
import { deepEqual, runCorFixture } from "./correlationCor";

type Data = Record<string, any>;

function executeCase(item: Data): Data {
  const op = item.op as string;
  const data = item.input ?? {};
  try {
    let result: unknown;
    if (op === "validate") {
      result = c.validateSnapshot(data.snapshot, Boolean(data.untrusted));
    } else if (op === "start_run") {
      result = c.startRun(
        data.parent,
        data.run_id,
        data.session_id,
        data.host
      );
    } else if (op === "start_action") {
      result = c.startAction(data.snapshot, data.action_id);
    } else if (op === "start_attempt") {
      result = c.startAttempt(data.snapshot, data.attempt_id);
    } else if (op === "authorize_retry") {
      result = c.authorizeRetry(data);
    } else if (op === "resume_run") {
      result = c.resumeRun(
        data.previous,
        data.new_run_id,
        data.checkpoint_ref,
        data.relation ?? "resume-of",
        data.host_scope_ref
      );
    } else if (op === "add_causal_link") {
      result = c.addCausalLink(
        data.snapshot,
        data.link,
        Boolean(data.untrusted)
      );
    } else if (op === "add_domain_ref") {
      result = c.addDomainRef(
        data.snapshot,
        data.ref,
        Boolean(data.untrusted)
      );
    } else if (op === "resolve_context") {
      result = c.resolveContext(
        data.explicit,
        data.ambient,
        Boolean(data.untrusted_explicit)
      );
    } else if (op === "project") {
      result = c.project(data.snapshot, {
        includeScopeRef: Boolean(data.include_scope_ref),
        includeDomainRefs: Boolean(data.include_domain_refs),
      });
    } else if (op === "validate_traceparent") {
      result = c.validateTraceparent(data);
    } else if (op === "format_traceparent") {
      result = c.formatTraceparent(
        data.trace_id,
        data.span_id,
        data.flags ?? "01"
      );
    } else if (op === "validate_tracestate") {
      result = c.validateTracestate(data);
    } else if (op === "encode_observation") {
      result = c.encodeObservation({
        traceId: data.trace_id,
        spanId: data.span_id,
        flags: data.flags ?? "01",
        tracestate: data.tracestate,
        traceparent: data.traceparent,
      });
    } else if (op === "decode_observation") {
      result = c.decodeObservation(data);
    } else if (op === "encode_envelope") {
      result = c.encodeEnvelope(data.snapshot);
    } else if (op === "decode_envelope") {
      result = c.decodeEnvelope(data);
    } else if (op === "encode_worker") {
      result = c.encodeWorker(data.snapshot);
    } else if (op === "decode_worker") {
      result = c.decodeWorker(data.payload);
    } else if (op === "encode_mcp_meta") {
      result = c.encodeMcpMeta(data.snapshot);
    } else if (op === "decode_mcp_meta") {
      result = c.decodeMcpMeta(data);
    } else if (op === "adopt_worker_context") {
      result = c.adoptWorkerContext(
        data.payload,
        data.local_run_id,
        data.session_id,
        data.host_scope_ref
      );
    } else if (op === "adopt_mcp_context") {
      result = c.adoptMcpContext(
        data.meta,
        data.local_run_id,
        data.session_id,
        data.host_scope_ref
      );
    } else if (op === "map_ref") {
      result = c.mapRef(
        data.product,
        data.kind,
        data.record,
        Boolean(data.trusted)
      );
    } else if (op === "map_nomivela_evidence") {
      result = c.mapNomivelaEvidence(data.record);
    } else if (op === "map_eidovela_context") {
      result = c.mapEidovelaContext(data.record, data.profile);
    } else if (op === "map_symbivela_record") {
      result = c.mapSymbivelaRecord(data.record);
    } else if (op === "map_rheovela_record") {
      result = c.mapRheovelaRecord(data.record);
    } else if (op === "map_aegivela_record") {
      result = c.mapAegivelaRecord(data.record);
    } else if (op === "map_harmovela_envelope") {
      result = c.mapHarmovelaEnvelope(data.record);
    } else if (op === "map_ontovela_assertion") {
      result = c.mapOntovelaAssertion(data.record);
    } else if (op === "map_ontovela_effect") {
      result = c.mapOntovelaEffect(data.record);
    } else if (op === "map_kelivela_record") {
      result = c.mapKelivelaRecord(data.record);
    } else {
      throw new Error(`unknown vector op: ${JSON.stringify(op)}`);
    }
    return { ok: true, result };
  } catch (error) {
    if (error instanceof c.CorrelationError) {
      return { ok: false, code: error.code };
    }
    if (c.errorCode(error)) {
      return { ok: false, code: c.errorCode(error) };
    }
    throw error;
  }
}

export function runFixture(
  fixture: Data,
  source = "<fixture>"
): number {
  if (!c.isRecord(fixture)) {
    throw new Error(`${source}: fixture root must be an object`);
  }
  if (fixture.specVersion !== "0.5.0") {
    throw new Error(`${source}: specVersion mismatch`);
  }
  const cases = fixture.cases;
  if (!Array.isArray(cases) || !cases.length) {
    throw new Error(`${source}: cases must not be empty`);
  }
  const seen = new Set<string>();
  for (const [index, item] of cases.entries()) {
    if (!c.isRecord(item)) {
      throw new Error(`${source}: case ${index} must be an object`);
    }
    const caseId = item.id;
    if (typeof caseId !== "string" || !caseId) {
      throw new Error(`${source}: case ${index} missing id`);
    }
    if (seen.has(caseId)) {
      throw new Error(`${source}: duplicate case id ${caseId}`);
    }
    seen.add(caseId);
    const expected = item.expect;
    if (
      !c.isRecord(expected) ||
      typeof expected.ok !== "boolean"
    ) {
      throw new Error(
        `${source}: case ${caseId} missing boolean expect.ok`
      );
    }
    if (expected.ok) {
      if (
        Object.keys(expected).length !== 2 ||
        !("result" in expected)
      ) {
        throw new Error(
          `${source}: case ${caseId} success expect must have ok and result`
        );
      }
    } else if (
      Object.keys(expected).length !== 2 ||
      typeof expected.code !== "string" ||
      !expected.code
    ) {
      throw new Error(
        `${source}: case ${caseId} failure expect must have ok and code`
      );
    }
    const actual = executeCase(item as Data);
    if (!deepEqual(actual, expected)) {
      throw new Error(
        `${source}: case ${caseId} expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`
      );
    }
  }
  return cases.length;
}

export function fixturePaths(directory: string): string[] {
  const names = ["correlation.json", "propagation.json", "mapping.json"];
  return names
    .map((name) => path.join(directory, name))
    .filter((file) => fs.existsSync(file));
}

export function runDirectory(directory: string): number {
  const paths = fixturePaths(directory);
  if (!paths.length) {
    throw new Error(`no 0.5.0 vector files found in ${directory}`);
  }
  let total = 0;
  for (const file of paths) {
    total += runFixture(
      JSON.parse(fs.readFileSync(file, "utf8")),
      path.basename(file)
    );
  }
  return total;
}

export function runCorDirectory(directory: string): number {
  const file = path.join(directory, "cor.json");
  return runCorFixture(
    JSON.parse(fs.readFileSync(file, "utf8")),
    path.basename(file)
  );
}

export function runCorrelationFixtures(directory: string): number {
  return runDirectory(directory) + runCorDirectory(directory);
}
