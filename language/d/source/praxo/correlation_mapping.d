module praxo.correlation_mapping;

import praxo.json : JSONType, JSONValue, equals;

import praxo.correlation_json;
import praxo.correlation_types;

package JSONValue textField(JSONValue record, string key) {
    auto value = jsonGet(record, key);
    if (!isJsonString(value) || value.str.length == 0 || !isTrimmed(value.str) ||
            hasControl(value.str)) {
        throw invalidError(key ~ " must be a non-empty trimmed string");
    }
    return JSONValue(value.str);
}

package void requireObject(JSONValue value, string label) {
    if (!isJsonObject(value)) throw invalidError(label ~ " must be an object");
}

package long integerField(JSONValue record, string key, long minimum = 1) {
    long value;
    auto raw = jsonGet(record, key);
    if (!jsonIntegerValue(raw, value) || value < minimum) {
        throw invalidError(key ~ " must be an integer");
    }
    return value;
}

package bool boolField(JSONValue record, string key) {
    auto raw = jsonGet(record, key);
    if (!isJsonBool(raw)) throw invalidError(key ~ " must be boolean");
    return jsonBoolValue(raw);
}

package JSONValue snakeCamelValue(JSONValue record, string snake, string camel, out string key) {
    bool hasSnake = (snake in record.object) !is null;
    bool hasCamel = (camel in record.object) !is null;
    if (hasSnake && hasCamel && !equals(record.object[snake], record.object[camel])) {
        throw invalidError("conflicting " ~ snake ~ "/" ~ camel ~ " fields");
    }
    if (hasSnake) {
        key = snake;
        return record.object[snake];
    }
    if (hasCamel) {
        key = camel;
        return record.object[camel];
    }
    key = "";
    return JSONValue(null);
}

private string productCoreType(string product, string kind, out bool foundProduct) {
    foundProduct = true;
    switch (product) {
        case "nomivela":
            if (kind == "registryAgent") return "registryAgent";
            if (kind == "namespace") return "namespace";
            if (kind == "instance") return "instance";
            if (kind == "evidence") return "external";
            return "";
        case "eidovela":
            if (kind == "verifiedContext") return "principal";
            return "";
        case "symbivela":
            if (kind == "approval") return "approval";
            if (kind == "humanDecision") return "humanDecision";
            return "";
        case "rheovela":
            if (kind == "process") return "process";
            if (kind == "event") return "event";
            return "";
        case "aegivela":
            if (kind == "policyEvaluation") return "policyEvaluation";
            if (kind == "policyDecision") return "policyDecision";
            if (kind == "approval") return "approval";
            if (kind == "grant") return "grant";
            if (kind == "evidence") return "external";
            return "";
        case "harmovela":
            if (kind == "envelope") return "correlation";
            if (kind == "event") return "event";
            return "";
        case "kelivela":
            if (kind == "sandbox") return "sandbox";
            if (kind == "operation") return "operation";
            return "";
        case "ontovela":
            if (kind == "twin") return "twin";
            if (kind == "assertion") return "assertion";
            if (kind == "snapshot") return "snapshot";
            if (kind == "effect") return "effect";
            if (kind == "receipt") return "receipt";
            return "";
        default:
            foundProduct = false;
            return "";
    }
}

JSONValue mapRef(JSONValue product, JSONValue kind, JSONValue record, bool trusted = false) {
    if (!isJsonString(product)) throw invalidError("unknown product");
    if (!isJsonString(kind)) throw invalidError("unknown product mapping kind");
    bool foundProduct;
    const string coreType = productCoreType(product.str, kind.str, foundProduct);
    if (!foundProduct) throw invalidError("unknown product");
    if (coreType.length == 0) throw invalidError("unknown product mapping kind");
    requireObject(record, "product record");
    JSONValue[string] refObject;
    refObject["source"] = JSONValue(product.str);
    refObject["type"] = JSONValue(coreType);
    refObject["id"] = textField(record, "id");
    if ("version" in record.object) refObject["version"] = textField(record, "version");
    if ("verified" in record.object && !isJsonBool(record.object["verified"])) {
        throw invalidError("verified must be boolean");
    }
    bool verified = "verified" in record.object ? jsonBoolValue(record.object["verified"]) : false;
    refObject["verified"] = JSONValue(trusted ? verified : false);
    return validateRefCore(JSONValue(refObject), [coreType], !trusted, true);
}

JSONValue mapRef(string product, string kind, JSONValue record, bool trusted = false) {
    return mapRef(JSONValue(product), JSONValue(kind), record, trusted);
}

JSONValue mapNomivelaEvidence(JSONValue record) {
    requireObject(record, "NOMIVELA evidence");
    auto source = textField(record, "source");
    auto correlationId = textField(record, "correlationId");
    auto explicitId = jsonGet(record, "id");
    string evidenceId;
    if (pyTruthy(explicitId)) {
        if (!isJsonString(explicitId)) throw invalidError("NOMIVELA evidence id must be a string");
        evidenceId = explicitId.str;
    } else {
        evidenceId = source.str ~ ":" ~ correlationId.str;
    }
    JSONValue[string] payload;
    payload["id"] = JSONValue(evidenceId);
    if ("version" in record.object) payload["version"] = copyJson(record.object["version"]);
    return mapRef(JSONValue("nomivela"), JSONValue("evidence"), JSONValue(payload), false);
}

private JSONValue validateEidovelaInstance(JSONValue value) {
    requireObject(value, "EIDOVELA instance");
    JSONValue[string] result;
    result["instanceId"] = textField(value, "instanceId");
    result["agentId"] = textField(value, "agentId");
    auto state = textField(value, "state");
    if (state.str != "pending" && state.str != "active" && state.str != "quarantined" &&
            state.str != "terminated" && state.str != "expired") {
        throw invalidError("EIDOVELA instance state not in frozen enum");
    }
    result["state"] = state;
    result["generation"] = JSONValue(integerField(value, "generation"));
    result["tokenable"] = JSONValue(boolField(value, "tokenable"));
    foreach (key; ["namespace", "workloadRegistrationId", "workloadId", "artifactDigest",
            "attestationRef", "leaseExpiresAt"]) {
        if (key in value.object) result[key] = textField(value, key);
    }
    return JSONValue(result);
}

private bool inStringList(string value, const string[] items) {
    foreach (item; items) if (item == value) return true;
    return false;
}

JSONValue mapEidovelaContext(JSONValue record, JSONValue profile) {
    requireObject(record, "EIDOVELA verified context");
    if (!isJsonString(profile) || (profile.str != "v2" && profile.str != "v3")) {
        throw invalidError("EIDOVELA profile must be v2 or v3");
    }
    const string profileText = profile.str;
    auto issuer = textField(record, "issuer");
    auto identityValue = jsonGetOr(record, "identityType", JSONValue(""));
    if (!isJsonString(identityValue) ||
            !inStringList(identityValue.str, ["interactive", "autonomous", "digitalEmployee", ""])) {
        throw invalidError("EIDOVELA identityType not in frozen enum");
    }
    const string identityType = identityValue.str;
    auto subject = jsonGet(record, "subjectRef");
    bool hasSubjectId = false;
    string subjectId;
    if (isJsonObject(subject)) {
        subjectId = textField(subject, "id").str;
        hasSubjectId = true;
    } else if (isJsonString(subject)) {
        subjectId = textField(record, "subjectRef").str;
        hasSubjectId = true;
    } else if (!isJsonNull(subject)) {
        throw invalidError("EIDOVELA subjectRef must be a string or object");
    }
    bool hasNamespace = false;
    string namespaceText;
    if (profileText == "v3") {
        if ("tenant_id" in record.object) {
            throw invalidError("EIDOVELA v3 uses namespace, not legacy tenant_id");
        }
        namespaceText = textField(record, "namespace").str;
        hasNamespace = true;
    }
    if (!hasSubjectId) {
        if (profileText != "v3" || identityType != "autonomous" ||
                !isJsonString(jsonGet(record, "agentId"))) {
            throw invalidError("EIDOVELA verified context requires subjectRef unless autonomous v3");
        }
    }
    JSONValue[string] result;
    result["profile"] = JSONValue(profileText);
    result["issuer"] = issuer;
    result["namespace"] = hasNamespace ? JSONValue(namespaceText) : JSONValue(null);
    if (hasSubjectId) {
        const string compositeId = issuer.str ~ ":" ~
            (hasNamespace ? namespaceText : "-") ~ ":" ~ subjectId;
        JSONValue[string] payload;
        payload["id"] = JSONValue(compositeId);
        payload["version"] = JSONValue(profileText);
        payload["verified"] = copyJson(jsonGetOr(record, "verified", JSONValue(false)));
        result["principalRef"] = mapRef(JSONValue("eidovela"),
            JSONValue("verifiedContext"), JSONValue(payload), false);
    }
    foreach (key; ["agentRef", "agentId", "registryClass", "authorityRootRef", "sponsorRef"]) {
        if (key in record.object) result[key] = textField(record, key);
    }
    if ("agentClass" in record.object) {
        auto agentClass = textField(record, "agentClass");
        if (agentClass.str != "twin" && agentClass.str != "service" &&
                agentClass.str != "ephemeral") {
            throw invalidError("EIDOVELA agentClass not in frozen enum");
        }
        result["agentClass"] = agentClass;
    }
    if ("identityType" in record.object) {
        result["identityType"] = JSONValue(identityType);
        if (identityType == "autonomous" && ("subjectRef" in record.object)) {
            throw invalidError("EIDOVELA autonomous identity must not carry subjectRef");
        }
    }
    if ("agentState" in record.object) {
        auto state = textField(record, "agentState");
        if (!inStringList(state.str, ["draft", "registered", "approved", "active",
                "suspended", "retired"])) {
            throw invalidError("EIDOVELA agentState not in frozen enum");
        }
        result["agentState"] = state;
    }
    if ("identityState" in record.object) {
        auto state = textField(record, "identityState");
        if (!inStringList(state.str, ["allocated", "bound", "active", "suspended", "revoked"])) {
            throw invalidError("EIDOVELA identityState not in frozen enum");
        }
        result["identityState"] = state;
    }
    foreach (key; ["agentEpoch", "identityEpoch"]) {
        if (key in record.object) result[key] = JSONValue(integerField(record, key));
    }
    if ("tokenable" in record.object) result["tokenable"] = JSONValue(boolField(record, "tokenable"));
    if ("instance" in record.object) {
        result["instance"] = validateEidovelaInstance(record.object["instance"]);
    }
    if (profileText == "v2" && ("tenant_id" in record.object)) {
        auto raw = record.object["tenant_id"];
        if (!isJsonString(raw) || trimPy(raw.str).length == 0) {
            throw invalidError("EIDOVELA raw tenant_id invalid");
        }
        result["rawTenantClaim"] = JSONValue(raw.str);
    }
    return JSONValue(result);
}

JSONValue mapEidovelaContext(JSONValue record, string profile) {
    return mapEidovelaContext(record, JSONValue(profile));
}

JSONValue mapSymbivelaRecord(JSONValue record) {
    requireObject(record, "SYMBIVELA record");
    auto kind = jsonGet(record, "kind");
    auto sourceSystem = jsonGet(record, "source_system");
    if (!isJsonNull(sourceSystem)) {
        if (!isJsonString(sourceSystem) ||
                (sourceSystem.str != "aegivela" && sourceSystem.str != "symbivela")) {
            throw invalidError("unknown SYMBIVELA source_system");
        }
    }
    if (isJsonString(kind) && kind.str == "approval") {
        const string source = !isJsonNull(sourceSystem) ? sourceSystem.str : "symbivela";
        auto identifier = pyOr(jsonGet(record, "approval_id"), jsonGet(record, "id"));
        if (source == "aegivela") {
            identifier = pyOr(jsonGet(record, "source_ref"), identifier);
        } else if (!isJsonNull(jsonGet(record, "source_ref"))) {
            identifier = textField(record, "source_ref");
        }
        JSONValue[string] payload;
        payload["id"] = copyJson(identifier);
        if ("version" in record.object) payload["version"] = copyJson(record.object["version"]);
        return mapRef(JSONValue(source), JSONValue("approval"), JSONValue(payload), false);
    }
    if (isJsonString(kind) && kind.str == "humanDecision") {
        auto identifier = pyOr(jsonGet(record, "decision_id"), jsonGet(record, "id"));
        JSONValue[string] payload;
        payload["id"] = copyJson(identifier);
        if ("version" in record.object) payload["version"] = copyJson(record.object["version"]);
        auto refValue = mapRef(JSONValue("symbivela"), JSONValue("humanDecision"),
            JSONValue(payload), false);
        if ("context_digest" in record.object) {
            JSONValue[string] result;
            result["ref"] = refValue;
            result["contextDigest"] = textField(record, "context_digest");
            return JSONValue(result);
        }
        return refValue;
    }
    throw invalidError("unknown SYMBIVELA mapping kind");
}

JSONValue mapRheovelaRecord(JSONValue record) {
    requireObject(record, "RHEOVELA record");
    auto kind = jsonGet(record, "kind");
    if (isJsonString(kind) && (kind.str == "process" || kind.str == "workItem" ||
            kind.str == "work_item")) {
        auto identifier = pyOr(pyOr(jsonGet(record, "stream_id"),
            jsonGet(record, "work_item_id")), jsonGet(record, "id"));
        JSONValue[string] payload;
        payload["id"] = copyJson(identifier);
        auto refValue = mapRef(JSONValue("rheovela"), JSONValue("process"),
            JSONValue(payload), false);
        if ("wal_time" in record.object) throw invalidError("RHEOVELA wall_time typo");
        auto lamport = ("lamport" in record.object)
            ? record.object["lamport"] : jsonGet(record, "lamport_clock");
        if (!isJsonNull(lamport)) {
            long lamportValue;
            if (!jsonIntegerValue(lamport, lamportValue) || lamportValue < 0) {
                throw invalidError("RHEOVELA lamport must be a non-negative integer");
            }
        }
        auto lease = jsonGet(record, "lease");
        if (!isJsonNull(lease)) {
            requireObject(lease, "RHEOVELA lease");
            if ("token" in lease.object && !isJsonString(lease.object["token"])) {
                throw invalidError("RHEOVELA lease token must be string");
            }
            if ("fencingToken" in lease.object && !isJsonString(lease.object["fencingToken"])) {
                throw invalidError("RHEOVELA fencingToken must be string");
            }
            if ("fencing_token" in lease.object && !isJsonString(lease.object["fencing_token"])) {
                throw invalidError("RHEOVELA fencing_token must be string");
            }
        }
        JSONValue[string] result;
        result["ref"] = refValue;
        result["orderingAuthority"] = JSONValue("rheovela");
        if (kind.str == "workItem" || kind.str == "work_item") {
            result["workItemId"] = ("work_item_id" in record.object)
                ? textField(record, "work_item_id") : textField(record, "id");
        }
        return JSONValue(result);
    }
    if (isJsonString(kind) && kind.str == "event") {
        auto id = textField(record, "id");
        JSONValue[string] payload;
        payload["id"] = id;
        auto refValue = mapRef(JSONValue("rheovela"), JSONValue("event"),
            JSONValue(payload), false);
        JSONValue[string] result;
        result["ref"] = refValue;
        result["orderingAuthority"] = JSONValue("rheovela");
        if ("stream_id" in record.object) result["streamId"] = textField(record, "stream_id");
        if (("lamport_clock" in record.object) || ("lamport" in record.object)) {
            auto lamport = ("lamport_clock" in record.object)
                ? record.object["lamport_clock"] : jsonGet(record, "lamport");
            long lamportValue;
            if (!jsonIntegerValue(lamport, lamportValue) || lamportValue < 0) {
                throw invalidError("RHEOVELA lamport_clock must be a non-negative integer");
            }
            result["lamportClock"] = JSONValue(lamportValue);
        }
        if ("wall_time" in record.object) result["wallTime"] = textField(record, "wall_time");
        return JSONValue(result);
    }
    throw invalidError("unknown RHEOVELA mapping kind");
}

JSONValue mapAegivelaRecord(JSONValue record) {
    requireObject(record, "AEGIVELA record");
    auto kind = textField(record, "kind");
    if (!inStringList(kind.str, ["policyEvaluation", "policyDecision", "approval", "grant",
            "evidence"])) {
        throw invalidError("unknown AEGIVELA mapping kind");
    }
    foreach (pair; [["trace_id", "traceId"], ["evaluation_id", "evaluationId"]]) {
        const string snake = pair[0];
        const string camel = pair[1];
        if ((snake in record.object) && (camel in record.object) &&
                !equals(record.object[snake], record.object[camel])) {
            throw invalidError("conflicting AEGIVELA " ~ snake ~ "/" ~ camel);
        }
    }
    if ("trace_id" in record.object) textField(record, "trace_id");
    if ("traceId" in record.object) textField(record, "traceId");
    JSONValue identifier;
    if (kind.str == "policyEvaluation") {
        identifier = pyOr(pyOr(jsonGet(record, "evaluationId"),
            jsonGet(record, "evaluation_id")), jsonGet(record, "id"));
    } else {
        identifier = pyOr(jsonGet(record, "decisionId"), jsonGet(record, "id"));
    }
    JSONValue[string] payload;
    payload["id"] = copyJson(identifier);
    if ("version" in record.object) payload["version"] = copyJson(record.object["version"]);
    JSONValue[string] result;
    result["ref"] = mapRef(JSONValue("aegivela"), kind, JSONValue(payload), false);
    auto evaluationId = pyOr(pyOr(jsonGet(record, "policyEvaluationId"),
        jsonGet(record, "evaluationId")), jsonGet(record, "evaluation_id"));
    if (kind.str == "policyDecision" && !isJsonNull(evaluationId)) {
        JSONValue[string] evalPayload;
        evalPayload["id"] = copyJson(evaluationId);
        result["evaluationRef"] = mapRef(JSONValue("aegivela"),
            JSONValue("policyEvaluation"), JSONValue(evalPayload), false);
    }
    return JSONValue(result);
}
