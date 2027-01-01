import { invalid } from "./correlationProfile";
import {
  _record,
  _text,
  mapRef,
} from "./correlationMapping";

export function mapSymbivelaRecord(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "SYMBIVELA record");
  const kind = record.kind;
  const sourceSystem = record.source_system;
  if (
    sourceSystem !== undefined &&
    sourceSystem !== null &&
    sourceSystem !== "aegivela" &&
    sourceSystem !== "symbivela"
  ) {
    throw invalid("unknown SYMBIVELA source_system");
  }
  if (kind === "approval") {
    const source = (sourceSystem as string | undefined) ?? "symbivela";
    let identifier = record.approval_id ?? record.id;
    if (source === "aegivela") {
      identifier = record.source_ref ?? identifier;
    } else if (record.source_ref !== undefined && record.source_ref !== null) {
      identifier = _text(record, "source_ref", "SYMBIVELA source_ref");
    }
    const payload: Record<string, unknown> = { id: identifier };
    if ("version" in record) payload.version = record.version;
    return mapRef(source, "approval", payload);
  }
  if (kind === "humanDecision") {
    const identifier = record.decision_id ?? record.id;
    const payload: Record<string, unknown> = { id: identifier };
    if ("version" in record) payload.version = record.version;
    const ref = mapRef("symbivela", "humanDecision", payload);
    if ("context_digest" in record) {
      return {
        ref,
        contextDigest: _text(
          record,
          "context_digest",
          "SYMBIVELA context_digest"
        ),
      };
    }
    return ref;
  }
  throw invalid("unknown SYMBIVELA mapping kind");
}

export function mapRheovelaRecord(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "RHEOVELA record");
  const kind = record.kind;
  if (kind === "process" || kind === "workItem" || kind === "work_item") {
    const identifier =
      record.stream_id ?? record.work_item_id ?? record.id;
    const ref = mapRef("rheovela", "process", { id: identifier });
    if ("wal_time" in record) throw invalid("RHEOVELA wall_time typo");
    const lamport = record.lamport ?? record.lamport_clock;
    if (
      lamport !== undefined &&
      lamport !== null &&
      (typeof lamport !== "number" || !Number.isInteger(lamport) || lamport < 0)
    ) {
      throw invalid("RHEOVELA lamport must be a non-negative integer");
    }
    const lease = record.lease;
    if (lease !== undefined && lease !== null) {
      const leaseRecord = _record(lease, "RHEOVELA lease");
      for (const key of ["token", "fencingToken", "fencing_token"]) {
        if (key in leaseRecord && typeof leaseRecord[key] !== "string") {
          throw invalid(`RHEOVELA ${key} must be string`);
        }
      }
    }
    const result: Record<string, unknown> = {
      ref,
      orderingAuthority: "rheovela",
    };
    if (kind === "workItem" || kind === "work_item") {
      result.workItemId =
        "work_item_id" in record
          ? _text(record, "work_item_id", "RHEOVELA work_item_id")
          : _text(record, "id", "RHEOVELA id");
    }
    return result;
  }
  if (kind === "event") {
    const ref = mapRef("rheovela", "event", {
      id: _text(record, "id"),
    });
    const result: Record<string, unknown> = {
      ref,
      orderingAuthority: "rheovela",
    };
    if ("stream_id" in record) {
      result.streamId = _text(record, "stream_id", "RHEOVELA stream_id");
    }
    if ("lamport_clock" in record || "lamport" in record) {
      const lamport = record.lamport_clock ?? record.lamport;
      if (
        typeof lamport !== "number" ||
        !Number.isInteger(lamport) ||
        lamport < 0
      ) {
        throw invalid(
          "RHEOVELA lamport_clock must be a non-negative integer"
        );
      }
      result.lamportClock = lamport;
    }
    if ("wall_time" in record) {
      result.wallTime = _text(record, "wall_time", "RHEOVELA wall_time");
    }
    return result;
  }
  throw invalid("unknown RHEOVELA mapping kind");
}

export function mapAegivelaRecord(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "AEGIVELA record");
  const kind = _text(record, "kind");
  if (
    ![
      "policyEvaluation", "policyDecision", "approval", "grant", "evidence",
    ].includes(kind)
  ) {
    throw invalid("unknown AEGIVELA mapping kind");
  }
  for (const [snake, camel] of [
    ["trace_id", "traceId"],
    ["evaluation_id", "evaluationId"],
  ]) {
    if (
      snake in record &&
      camel in record &&
      record[snake] !== record[camel]
    ) {
      throw invalid(`conflicting AEGIVELA ${snake}/${camel}`);
    }
  }
  if ("trace_id" in record) {
    _text(record, "trace_id", "AEGIVELA trace_id");
  }
  if ("traceId" in record) {
    _text(record, "traceId", "AEGIVELA traceId");
  }
  const identifier =
    kind === "policyEvaluation"
      ? record.evaluationId ?? record.evaluation_id ?? record.id
      : record.decisionId ?? record.id;
  const payload: Record<string, unknown> = { id: identifier };
  if ("version" in record) payload.version = record.version;
  const result: Record<string, unknown> = {
    ref: mapRef("aegivela", kind, payload),
  };
  const evaluationId =
    record.policyEvaluationId ??
    record.evaluationId ??
    record.evaluation_id;
  if (kind === "policyDecision" && evaluationId !== undefined) {
    result.evaluationRef = mapRef("aegivela", "policyEvaluation", {
      id: evaluationId,
    });
  }
  return result;
}

export function mapHarmovelaEnvelope(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "Harmovela envelope");
  const envelopeId = _text(record, "id");
  _text(record, "source");
  const eventRef = mapRef("harmovela", "event", { id: envelopeId });
  const result: Record<string, unknown> = {
    eventRef,
    causalLinks: [],
  };
  if ("correlation_id" in record) {
    result.correlationRef = {
      source: "harmovela",
      type: "correlation",
      id: _text(record, "correlation_id"),
      verified: false,
    };
  }
  if ("causation_id" in record) {
    (result.causalLinks as Array<Record<string, unknown>>).push({
      type: "triggered-by",
      target: {
        source: "harmovela",
        type: "event",
        id: _text(record, "causation_id"),
        verified: false,
      },
    });
  }
  for (const key of [
    "target", "topic", "session_id", "conversation_id", "task_id",
    "parent_task_id",
  ]) {
    if (key in record) {
      result[key] = _text(record, key, `Harmovela ${key}`);
    }
  }
  if ("delivery" in record) {
    const delivery = _record(record.delivery, "Harmovela delivery");
    if (
      "mode" in delivery &&
      !["best_effort", "at_least_once", "replayable"].includes(
        String(delivery.mode)
      )
    ) {
      throw invalid("Harmovela delivery.mode not in frozen enum");
    }
    if (
      "sequence" in delivery &&
      (typeof delivery.sequence !== "number" ||
        !Number.isInteger(delivery.sequence) ||
        delivery.sequence < 0)
    ) {
      throw invalid(
        "Harmovela delivery.sequence must be non-negative integer"
      );
    }
    if ("cursor" in delivery) {
      _text(delivery, "cursor", "Harmovela delivery.cursor");
    }
    if ("ack" in delivery && typeof delivery.ack !== "boolean") {
      throw invalid("Harmovela delivery.ack must be boolean");
    }
  }
  if ("source_trust" in record) {
    if (
      !["verified", "attested", "unverified", "signed"].includes(
        String(record.source_trust)
      )
    ) {
      throw invalid("Harmovela source_trust not in frozen enum");
    }
    result.sourceTrust = record.source_trust;
  }
  if ("evidence_chain" in record) {
    const chain = record.evidence_chain;
    if (!Array.isArray(chain)) {
      throw invalid("Harmovela evidence_chain must be array");
    }
    result.evidenceChain = chain.map((item) => {
      const entry = _record(item, "Harmovela evidence_chain item");
      return {
        source: _text(entry, "source", "Harmovela evidence source"),
        id: _text(entry, "id", "Harmovela evidence id"),
      };
    });
  }
  return result;
}
