module praxo.correlation_mapping_world;

import praxo.json : JSONType, JSONValue;

import praxo.correlation_json;
import praxo.correlation_types;
import praxo.correlation_mapping;

private bool inList(string value, const string[] items) {
    foreach (item; items) if (item == value) return true;
    return false;
}

private void validateObserved(JSONValue record, string label) {
    auto sourceVerified = jsonGetWithFallbackKey(record, "sourceVerified", "source_verified");
    auto sourceClass = jsonGetWithFallbackKey(record, "sourceClass", "source_class");
    auto evidence = jsonGetWithFallbackKey(record, "evidenceRef", "evidence_ref");
    if (!isJsonBool(sourceVerified) || !jsonBoolValue(sourceVerified)) {
        throw invalidError(label ~ ": observed state requires sourceVerified");
    }
    if (!isJsonString(sourceClass) || sourceClass.str != "independent-observer") {
        throw invalidError(label ~ ": observed state requires independent-observer");
    }
    if (!isJsonObject(evidence) || evidence.object.length == 0) {
        throw invalidError(label ~ ": observed state requires evidenceRef");
    }
    validateRefCore(evidence, null, false);
}

JSONValue mapOntovelaAssertion(JSONValue record) {
    requireObject(record, "ONTOVELA StateAssertion");
    auto assertionId = jsonGet(record, "id");
    if (!isJsonString(assertionId)) throw invalidError("ONTOVELA id required");
    assertionId = textField(record, "id");
    textField(record, "source");
    string kindKey;
    auto stateKindValue = snakeCamelValue(record, "state_kind", "stateKind", kindKey);
    if (!isJsonString(stateKindValue)) throw invalidError("ONTOVELA stateKind required");
    auto stateKind = textField(record, kindKey);
    if (!inList(stateKind.str, ["observed", "reported", "derived", "inferred",
            "predicted", "simulated"])) {
        throw invalidError("ONTOVELA stateKind not in frozen enum");
    }
    string basisKey;
    auto basisValue = snakeCamelValue(record, "basis_status", "basisStatus", basisKey);
    if (isJsonNull(basisValue)) basisValue = JSONValue("ready");
    if (!isJsonString(basisValue)) throw invalidError("ONTOVELA basisStatus not in frozen enum");
    const string basisStatus = basisValue.str;
    if (!inList(basisStatus, ["ready", "stale", "unknown", "conflicted"])) {
        throw invalidError("ONTOVELA basisStatus not in frozen enum");
    }
    if (basisStatus == "ready" && !inList(stateKind.str, ["observed", "reported", "derived"])) {
        throw invalidError("ONTOVELA ready basis requires observed, reported or derived state");
    }
    if (stateKind.str == "observed") validateObserved(record, "ONTOVELA assertion");
    JSONValue[string] refPayload;
    refPayload["id"] = assertionId;
    auto refValue = mapRef(JSONValue("ontovela"), JSONValue("assertion"),
        JSONValue(refPayload), false);
    JSONValue[string] result;
    result["assertionRef"] = refValue;
    result["stateKind"] = stateKind;
    result["basisStatus"] = JSONValue(basisStatus);
    string evidenceKey;
    auto evidence = snakeCamelValue(record, "evidence_ref", "evidenceRef", evidenceKey);
    if (!isJsonNull(evidence)) {
        result["evidenceRef"] = validateRefCore(evidence, null, true);
    }
    string[][] timeFields = [
        ["event_time", "eventTime", "eventTime"],
        ["system_time", "systemTime", "systemTime"],
        ["as_of", "asOf", "asOf"],
        ["as_known", "asKnown", "asKnown"],
    ];
    foreach (field; timeFields) {
        string key;
        auto value = snakeCamelValue(record, field[0], field[1], key);
        if (!isJsonNull(value)) {
            if (!isJsonString(value)) throw invalidError("ONTOVELA " ~ field[2] ~ " must be string");
            result[field[2]] = JSONValue(value.str);
        }
    }
    return JSONValue(result);
}

JSONValue mapOntovelaEffect(JSONValue record) {
    requireObject(record, "ONTOVELA effect");
    auto effectId = ("effectId" in record.object)
        ? record.object["effectId"] : jsonGet(record, "effect_id");
    if (!isJsonString(effectId)) throw invalidError("ONTOVELA effectId must be string");
    const string effectIdKey = ("effectId" in record.object) ? "effectId" : "effect_id";
    effectId = textField(record, effectIdKey);
    string kindKey;
    auto stateKindValue = snakeCamelValue(record, "state_kind", "stateKind", kindKey);
    if (!isJsonString(stateKindValue)) {
        throw invalidError("ONTOVELA effect stateKind is required and must be in frozen enum");
    }
    auto stateKind = textField(record, kindKey);
    if (!inList(stateKind.str, ["observed", "reported", "derived", "inferred",
            "predicted", "simulated"])) {
        throw invalidError("ONTOVELA effect stateKind is required and must be in frozen enum");
    }
    if (stateKind.str == "observed") validateObserved(record, "ONTOVELA effect");
    string evidenceKey;
    auto evidence = snakeCamelValue(record, "evidence_ref", "evidenceRef", evidenceKey);
    if (!isJsonObject(evidence)) throw invalidError("ONTOVELA effect requires evidenceRef");
    JSONValue[string] effectPayload;
    effectPayload["id"] = effectId;
    auto effectRef = mapRef(JSONValue("ontovela"), JSONValue("effect"),
        JSONValue(effectPayload), false);
    auto assertionId = pyOr(pyOr(jsonGet(record, "assertionId"),
        jsonGet(record, "assertion_id")), JSONValue("effect:" ~ effectId.str));
    if (!isJsonString(assertionId)) throw invalidError("ONTOVELA assertionId must be a string");
    JSONValue[string] assertionPayload;
    assertionPayload["id"] = JSONValue(assertionId.str);
    auto assertionRef = mapRef(JSONValue("ontovela"), JSONValue("assertion"),
        JSONValue(assertionPayload), false);
    JSONValue[string] result;
    result["effectRef"] = effectRef;
    result["assertionRef"] = assertionRef;
    result["stateKind"] = stateKind;
    result["evidenceRef"] = validateRefCore(record.object[evidenceKey], null, true);
    foreach (field; [["event_time", "eventTime", "eventTime"],
            ["system_time", "systemTime", "systemTime"]]) {
        string key;
        auto value = snakeCamelValue(record, field[0], field[1], key);
        if (!isJsonNull(value)) {
            if (!isJsonString(value)) throw invalidError("ONTOVELA " ~ field[2] ~ " must be string");
            result[field[2]] = JSONValue(value.str);
        }
    }
    return JSONValue(result);
}

JSONValue mapHarmovelaEnvelope(JSONValue record) {
    requireObject(record, "Harmovela envelope");
    auto envelopeId = textField(record, "id");
    textField(record, "source");
    JSONValue[string] eventPayload;
    eventPayload["id"] = envelopeId;
    auto eventRef = mapRef(JSONValue("harmovela"), JSONValue("event"),
        JSONValue(eventPayload), false);
    JSONValue[string] result;
    result["eventRef"] = eventRef;
    result["causalLinks"] = jsonEmptyArray();
    if ("correlation_id" in record.object) {
        JSONValue[string] correlationRef;
        correlationRef["source"] = JSONValue("harmovela");
        correlationRef["type"] = JSONValue("correlation");
        correlationRef["id"] = textField(record, "correlation_id");
        correlationRef["verified"] = JSONValue(false);
        result["correlationRef"] = JSONValue(correlationRef);
    }
    if ("causation_id" in record.object) {
        JSONValue[string] target;
        target["source"] = JSONValue("harmovela");
        target["type"] = JSONValue("event");
        target["id"] = textField(record, "causation_id");
        target["verified"] = JSONValue(false);
        JSONValue[string] link;
        link["type"] = JSONValue("triggered-by");
        link["target"] = JSONValue(target);
        JSONValue[] links = [JSONValue(link)];
        result["causalLinks"] = JSONValue(links);
    }
    foreach (key; ["target", "topic", "session_id", "conversation_id", "task_id",
            "parent_task_id"]) {
        if (key in record.object) result[key] = textField(record, key);
    }
    if ("delivery" in record.object) {
        auto delivery = record.object["delivery"];
        requireObject(delivery, "Harmovela delivery");
        if ("mode" in delivery.object) {
            auto mode = delivery.object["mode"];
            if (!isJsonString(mode) ||
                    !inList(mode.str, ["best_effort", "at_least_once", "replayable"])) {
                throw invalidError("Harmovela delivery.mode not in frozen enum");
            }
        }
        if ("sequence" in delivery.object) {
            long sequenceValue;
            if (!jsonIntegerValue(delivery.object["sequence"], sequenceValue) ||
                    sequenceValue < 0) {
                throw invalidError("Harmovela delivery.sequence must be non-negative integer");
            }
        }
        if ("cursor" in delivery.object) textField(delivery, "cursor");
        if ("ack" in delivery.object && !isJsonBool(delivery.object["ack"])) {
            throw invalidError("Harmovela delivery.ack must be boolean");
        }
    }
    if ("source_trust" in record.object) {
        auto trust = record.object["source_trust"];
        if (!isJsonString(trust) ||
                !inList(trust.str, ["verified", "attested", "unverified", "signed"])) {
            throw invalidError("Harmovela source_trust not in frozen enum");
        }
        result["sourceTrust"] = JSONValue(trust.str);
    }
    if ("evidence_chain" in record.object) {
        auto chain = record.object["evidence_chain"];
        if (!isJsonArray(chain)) throw invalidError("Harmovela evidence_chain must be array");
        JSONValue[] normalized;
        foreach (item; chain.array) {
            requireObject(item, "Harmovela evidence_chain item");
            JSONValue[string] entry;
            entry["source"] = textField(item, "source");
            entry["id"] = textField(item, "id");
            normalized ~= JSONValue(entry);
        }
        result["evidenceChain"] = JSONValue(normalized);
    }
    return JSONValue(result);
}

private bool jsonEqualsZero(JSONValue value) {
    if (value.type == JSONType.integer) return value.integer == 0;
    if (value.type == JSONType.uinteger) return value.uinteger == 0;
    if (value.type == JSONType.float_) return value.floating == 0.0;
    if (value.type == JSONType.false_) return true;
    return false;
}

JSONValue mapKelivelaRecord(JSONValue record) {
    requireObject(record, "Kelivela record");
    auto kind = jsonGet(record, "kind");
    if (!isJsonString(kind) || (kind.str != "sandbox" && kind.str != "operation")) {
        throw invalidError("unknown Kelivela mapping kind");
    }
    JSONValue[string] payload;
    payload["id"] = textField(record, "id");
    auto refValue = mapRef(JSONValue("kelivela"), JSONValue(kind.str),
        JSONValue(payload), false);
    JSONValue[string] result;
    result["ref"] = refValue;
    if (kind.str != "operation") return JSONValue(result);
    auto state = jsonGet(record, "state");
    bool hasState = false;
    string stateText;
    if (!isJsonNull(state)) {
        if (!isJsonString(state) || !inList(state.str, ["queued", "running",
                "cancel_requested", "outcome_unknown", "succeeded", "failed", "canceled"])) {
            throw invalidError("Kelivela operation state not in frozen enum");
        }
        hasState = true;
        stateText = state.str;
        result["state"] = JSONValue(stateText);
    }
    auto stopEvidence = jsonGetWithFallbackKey(record, "stopEvidence", "stop_evidence");
    bool hasStopEvidence = false;
    string stopEvidenceText;
    if (!isJsonNull(stopEvidence)) {
        if (!isJsonString(stopEvidence) || stopEvidence.str.length == 0) {
            throw invalidError("Kelivela stopEvidence must be non-empty string");
        }
        hasStopEvidence = true;
        stopEvidenceText = stopEvidence.str;
        result["stopEvidence"] = JSONValue(stopEvidenceText);
    }
    auto effect = jsonGetWithFallbackKey(record, "effectCertainty", "effect_certainty");
    bool hasEffect = false;
    if (!isJsonNull(effect)) {
        if (!isJsonString(effect) || !inList(effect.str, ["not-started",
                "proven-no-effect", "committed", "unknown"])) {
            throw invalidError("Kelivela effectCertainty not in frozen enum");
        }
        hasEffect = true;
        result["effectCertainty"] = JSONValue(effect.str);
    }
    if (hasState || hasStopEvidence || hasEffect) {
        if (!("effectCertainty" in result)) {
            string computed;
            if ((hasState && stateText == "queued") ||
                    (hasState && stateText == "canceled" && hasStopEvidence &&
                    stopEvidenceText == "not_started")) {
                computed = "not-started";
            } else if (hasState && stateText == "outcome_unknown") {
                computed = "unknown";
            } else if (hasState && stateText == "succeeded" &&
                    jsonEqualsZero(jsonGetWithFallbackKey(record, "exitCode", "exit_code"))) {
                computed = "committed";
            } else {
                computed = "unknown";
            }
            result["effectCertainty"] = JSONValue(computed);
        }
        if (hasState && stateText == "outcome_unknown") {
            if (result["effectCertainty"].str != "unknown") {
                throw invalidError("Kelivela outcome_unknown requires unknown effect certainty");
            }
            result["outcomeUnknown"] = JSONValue(true);
            result["retryAuthorized"] = JSONValue(false);
        }
        if (result["effectCertainty"].str == "unknown") {
            result["retryAuthorized"] = JSONValue(false);
        }
    }
    return JSONValue(result);
}
