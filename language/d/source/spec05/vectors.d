module spec05.vectors;

import std.stdio : writeln;

import praxo.json : JSONType, JSONValue, equals;
import praxo.correlation;
import spec05.support;

private JSONValue defaultFlags(JSONValue data) {
    return fieldOr(data, "flags", JSONValue("01"));
}

private JSONValue defaultRelation(JSONValue data) {
    return fieldOr(data, "relation", JSONValue("resume-of"));
}

private JSONValue executeCorrelationOp(string op, JSONValue data) {
    switch (op) {
        case "validate":
            return validate(field(data, "snapshot"), boolField(data, "untrusted"));
        case "start_run":
            return startRun(field(data, "parent"), field(data, "run_id"),
                field(data, "session_id"), field(data, "host"));
        case "start_action":
            return startAction(field(data, "snapshot"), field(data, "action_id"));
        case "start_attempt":
            return startAttempt(field(data, "snapshot"), field(data, "attempt_id"));
        case "authorize_retry":
            return authorizeRetry(data);
        case "resume_run":
            return resumeRun(field(data, "previous"), field(data, "new_run_id"),
                field(data, "checkpoint_ref"), defaultRelation(data),
                field(data, "host_scope_ref"));
        case "add_causal_link":
            return addCausalLink(field(data, "snapshot"), field(data, "link"),
                boolField(data, "untrusted"));
        case "add_domain_ref":
            return addDomainRef(field(data, "snapshot"), field(data, "ref"),
                boolField(data, "untrusted"));
        case "resolve_context":
            return resolveContext(field(data, "explicit"), field(data, "ambient"),
                boolField(data, "untrusted_explicit"));
        case "project":
            return project(field(data, "snapshot"),
                boolField(data, "include_scope_ref"),
                boolField(data, "include_domain_refs"));
        default:
            return JSONValue(null);
    }
}

private JSONValue executePropagationOp(string op, JSONValue data) {
    switch (op) {
        case "validate_traceparent":
            return validateTraceparent(data);
        case "format_traceparent":
            return JSONValue(formatTraceparent(field(data, "trace_id"),
                field(data, "span_id"), defaultFlags(data)));
        case "validate_tracestate":
            return validateTracestate(data);
        case "encode_observation":
            return encodeObservation(field(data, "trace_id"), field(data, "span_id"),
                defaultFlags(data), field(data, "tracestate"), field(data, "traceparent"));
        case "decode_observation":
            return decodeObservation(data);
        case "encode_envelope":
            return encodeEnvelope(field(data, "snapshot"));
        case "decode_envelope":
            return decodeEnvelope(data);
        case "encode_worker":
            return JSONValue(encodeWorker(field(data, "snapshot")));
        case "decode_worker":
            return decodeWorker(field(data, "payload"));
        case "encode_mcp_meta":
            return encodeMcpMeta(field(data, "snapshot"));
        case "decode_mcp_meta":
            return decodeMcpMeta(data);
        case "adopt_worker_context":
            return adoptWorkerContext(field(data, "payload"), field(data, "local_run_id"),
                field(data, "session_id"), field(data, "host_scope_ref"));
        case "adopt_mcp_context":
            return adoptMcpContext(field(data, "meta"), field(data, "local_run_id"),
                field(data, "session_id"), field(data, "host_scope_ref"));
        default:
            return JSONValue(null);
    }
}

private JSONValue executeMappingOp(string op, JSONValue data) {
    switch (op) {
        case "map_ref":
            return mapRef(field(data, "product"), field(data, "kind"),
                field(data, "record"), boolField(data, "trusted"));
        case "map_nomivela_evidence":
            return mapNomivelaEvidence(field(data, "record"));
        case "map_eidovela_context":
            return mapEidovelaContext(field(data, "record"), field(data, "profile"));
        case "map_symbivela_record":
            return mapSymbivelaRecord(field(data, "record"));
        case "map_rheovela_record":
            return mapRheovelaRecord(field(data, "record"));
        case "map_aegivela_record":
            return mapAegivelaRecord(field(data, "record"));
        case "map_harmovela_envelope":
            return mapHarmovelaEnvelope(field(data, "record"));
        case "map_ontovela_assertion":
            return mapOntovelaAssertion(field(data, "record"));
        case "map_ontovela_effect":
            return mapOntovelaEffect(field(data, "record"));
        case "map_kelivela_record":
            return mapKelivelaRecord(field(data, "record"));
        default:
            return JSONValue(null);
    }
}

JSONValue executeCase(JSONValue testCase) {
    const string op = stringField(testCase, "op");
    auto data = field(testCase, "input");
    JSONValue[string] outcome;
    try {
        JSONValue result;
        bool isCorrelation = false;
        bool isPropagation = false;
        bool isMapping = false;
        switch (op) {
            case "validate":
            case "start_run":
            case "start_action":
            case "start_attempt":
            case "authorize_retry":
            case "resume_run":
            case "add_causal_link":
            case "add_domain_ref":
            case "resolve_context":
            case "project":
                isCorrelation = true;
                break;
            case "validate_traceparent":
            case "format_traceparent":
            case "validate_tracestate":
            case "encode_observation":
            case "decode_observation":
            case "encode_envelope":
            case "decode_envelope":
            case "encode_worker":
            case "decode_worker":
            case "encode_mcp_meta":
            case "decode_mcp_meta":
            case "adopt_worker_context":
            case "adopt_mcp_context":
                isPropagation = true;
                break;
            case "map_ref":
            case "map_nomivela_evidence":
            case "map_eidovela_context":
            case "map_symbivela_record":
            case "map_rheovela_record":
            case "map_aegivela_record":
            case "map_harmovela_envelope":
            case "map_ontovela_assertion":
            case "map_ontovela_effect":
            case "map_kelivela_record":
                isMapping = true;
                break;
            default:
                throw new Exception("unknown vector op: " ~ op);
        }
        if (isCorrelation) {
            result = executeCorrelationOp(op, data);
        } else if (isPropagation) {
            result = executePropagationOp(op, data);
        } else if (isMapping) {
            result = executeMappingOp(op, data);
        }
        outcome["ok"] = JSONValue(true);
        outcome["result"] = result;
    } catch (CorrelationException error) {
        outcome["ok"] = JSONValue(false);
        outcome["code"] = JSONValue(error.code);
    }
    return JSONValue(outcome);
}

int runVectorFixture(JSONValue fixture, string source, bool verbose = true) {
    check05(isObject(fixture), source ~ ": fixture root must be an object");
    check05(field(fixture, "specVersion").type == JSONType.string &&
        field(fixture, "specVersion").str == "0.5.0", source ~ ": specVersion mismatch");
    auto cases = field(fixture, "cases");
    check05(isArray(cases) && cases.array.length > 0, source ~ ": cases must not be empty");
    string[] seen;
    int count = 0;
    foreach (testCase; cases.array) {
        check05(isObject(testCase), source ~ ": case must be an object");
        const string caseId = stringField(testCase, "id");
        check05(caseId.length > 0, source ~ ": case missing id");
        foreach (existing; seen) check05(existing != caseId, source ~ ": duplicate case id " ~ caseId);
        seen ~= caseId;
        auto expected = field(testCase, "expect");
        check05(isObject(expected), source ~ ": case " ~ caseId ~ " missing expect");
        auto actual = executeCase(testCase);
        if (!equals(actual, expected)) {
            throw new Exception("SPEC05 vector " ~ source ~ " case " ~ caseId ~
                " expected " ~ canonicalJsonText(expected) ~ " got " ~ canonicalJsonText(actual));
        }
        count++;
    }
    if (verbose) writeln("SPEC05 vector fixture ", source, " passed cases=", count);
    return count;
}
