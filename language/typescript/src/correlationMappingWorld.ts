import {
  EFFECT_CERTAINTIES,
  REAL_BASIS_ALLOWED_KINDS,
  WORLD_BASIS_STATUSES,
  WORLD_STATE_KINDS,
  invalid,
} from "./correlationProfile";
import { _record, _snakeCamel, _text, mapRef } from "./correlationMapping";
import { isRecord, validateRef } from "./correlationValidation";

function validateObserved(
  record: Record<string, unknown>,
  label: string
): void {
  const sourceVerified =
    record.sourceVerified ?? record.source_verified;
  const sourceClass = record.sourceClass ?? record.source_class;
  const evidence = record.evidenceRef ?? record.evidence_ref;
  if (sourceVerified !== true) {
    throw invalid(`${label}: observed state requires sourceVerified`);
  }
  if (sourceClass !== "independent-observer") {
    throw invalid(
      `${label}: observed state requires independent-observer`
    );
  }
  if (!isRecord(evidence) || !Object.keys(evidence).length) {
    throw invalid(`${label}: observed state requires evidenceRef`);
  }
  validateRef(evidence);
}

export function mapOntovelaAssertion(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "ONTOVELA StateAssertion");
  if (typeof record.id !== "string") {
    throw invalid("ONTOVELA id required");
  }
  const assertionId = _text(record, "id");
  _text(record, "source");
  const [kindKey, rawStateKind] = _snakeCamel(
    record,
    "state_kind",
    "stateKind"
  );
  if (typeof rawStateKind !== "string") {
    throw invalid("ONTOVELA stateKind required");
  }
  const stateKind = _text(record, kindKey);
  if (!(WORLD_STATE_KINDS as readonly string[]).includes(stateKind)) {
    throw invalid("ONTOVELA stateKind not in frozen enum");
  }
  const [, rawBasis] = _snakeCamel(record, "basis_status", "basisStatus");
  const basisStatus = rawBasis === undefined ? "ready" : rawBasis;
  if (
    typeof basisStatus !== "string" ||
    !(WORLD_BASIS_STATUSES as readonly string[]).includes(basisStatus)
  ) {
    throw invalid("ONTOVELA basisStatus not in frozen enum");
  }
  if (
    basisStatus === "ready" &&
    !(REAL_BASIS_ALLOWED_KINDS as readonly string[]).includes(stateKind)
  ) {
    throw invalid(
      "ONTOVELA ready basis requires observed, reported or derived state"
    );
  }
  if (stateKind === "observed") {
    validateObserved(record, "ONTOVELA assertion");
  }
  const ref = mapRef("ontovela", "assertion", { id: assertionId });
  const result: Record<string, unknown> = {
    assertionRef: ref,
    stateKind,
    basisStatus,
  };
  const [, evidence] = _snakeCamel(record, "evidence_ref", "evidenceRef");
  if (evidence !== undefined && evidence !== null) {
    result.evidenceRef = validateRef(evidence, null, true);
  }
  for (const [snake, camel, out] of [
    ["event_time", "eventTime", "eventTime"],
    ["system_time", "systemTime", "systemTime"],
    ["as_of", "asOf", "asOf"],
    ["as_known", "asKnown", "asKnown"],
  ]) {
    const [, value] = _snakeCamel(record, snake, camel);
    if (value !== undefined && value !== null) {
      if (typeof value !== "string") {
        throw invalid(`ONTOVELA ${out} must be string`);
      }
      result[out] = value;
    }
  }
  return result;
}

export function mapOntovelaEffect(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "ONTOVELA effect");
  const rawEffectId = record.effectId ?? record.effect_id;
  if (typeof rawEffectId !== "string") {
    throw invalid("ONTOVELA effectId must be string");
  }
  const effectId = _text(
    record,
    "effectId" in record ? "effectId" : "effect_id"
  );
  const [kindKey, rawStateKind] = _snakeCamel(
    record,
    "state_kind",
    "stateKind"
  );
  if (typeof rawStateKind !== "string") {
    throw invalid(
      "ONTOVELA effect stateKind is required and must be in frozen enum"
    );
  }
  const stateKind = _text(record, kindKey);
  if (!(WORLD_STATE_KINDS as readonly string[]).includes(stateKind)) {
    throw invalid(
      "ONTOVELA effect stateKind is required and must be in frozen enum"
    );
  }
  if (stateKind === "observed") {
    validateObserved(record, "ONTOVELA effect");
  }
  const [evidenceKey, evidence] = _snakeCamel(
    record,
    "evidence_ref",
    "evidenceRef"
  );
  if (!isRecord(evidence)) {
    throw invalid("ONTOVELA effect requires evidenceRef");
  }
  const effectRef = mapRef("ontovela", "effect", { id: effectId });
  const assertionId =
    record.assertionId ?? record.assertion_id ?? `effect:${effectId}`;
  if (typeof assertionId !== "string") {
    throw invalid("ONTOVELA assertionId must be a string");
  }
  const assertionRef = mapRef("ontovela", "assertion", {
    id: assertionId,
  });
  const result: Record<string, unknown> = {
    effectRef,
    assertionRef,
    stateKind,
    evidenceRef: validateRef(record[evidenceKey], null, true),
  };
  for (const [snake, camel, out] of [
    ["event_time", "eventTime", "eventTime"],
    ["system_time", "systemTime", "systemTime"],
  ]) {
    const [, value] = _snakeCamel(record, snake, camel);
    if (value !== undefined && value !== null) {
      if (typeof value !== "string") {
        throw invalid(`ONTOVELA ${out} must be string`);
      }
      result[out] = value;
    }
  }
  return result;
}

export function mapKelivelaRecord(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "Kelivela record");
  const kind = record.kind;
  let ref: Record<string, unknown>;
  if (kind === "sandbox") {
    ref = mapRef("kelivela", "sandbox", { id: _text(record, "id") });
  } else if (kind === "operation") {
    ref = mapRef("kelivela", "operation", { id: _text(record, "id") });
  } else {
    throw invalid("unknown Kelivela mapping kind");
  }
  const result: Record<string, unknown> = { ref };
  if (kind !== "operation") return result;
  const state = record.state;
  if (state !== undefined && state !== null) {
    if (
      ![
        "queued", "running", "cancel_requested", "outcome_unknown",
        "succeeded", "failed", "canceled",
      ].includes(String(state))
    ) {
      throw invalid("Kelivela operation state not in frozen enum");
    }
    result.state = state;
  }
  const stopEvidence = record.stopEvidence ?? record.stop_evidence;
  if (stopEvidence !== undefined && stopEvidence !== null) {
    if (typeof stopEvidence !== "string" || !stopEvidence) {
      throw invalid("Kelivela stopEvidence must be non-empty string");
    }
    result.stopEvidence = stopEvidence;
  }
  const effect = record.effectCertainty ?? record.effect_certainty;
  if (effect !== undefined && effect !== null) {
    if (
      typeof effect !== "string" ||
      !(EFFECT_CERTAINTIES as readonly string[]).includes(effect)
    ) {
      throw invalid("Kelivela effectCertainty not in frozen enum");
    }
    result.effectCertainty = effect;
  }
  if (
    (state !== undefined && state !== null) ||
    (stopEvidence !== undefined && stopEvidence !== null) ||
    (effect !== undefined && effect !== null)
  ) {
    if (!("effectCertainty" in result)) {
      if (
        state === "queued" ||
        (state === "canceled" && stopEvidence === "not_started")
      ) {
        result.effectCertainty = "not-started";
      } else if (state === "outcome_unknown") {
        result.effectCertainty = "unknown";
      } else if (
        state === "succeeded" &&
        (record.exitCode ?? record.exit_code) === 0
      ) {
        result.effectCertainty = "committed";
      } else {
        result.effectCertainty = "unknown";
      }
    }
    if (state === "outcome_unknown") {
      if (result.effectCertainty !== "unknown") {
        throw invalid(
          "Kelivela outcome_unknown requires unknown effect certainty"
        );
      }
      result.outcomeUnknown = true;
      result.retryAuthorized = false;
    }
    if (result.effectCertainty === "unknown") {
      result.retryAuthorized = false;
    }
  }
  return result;
}
