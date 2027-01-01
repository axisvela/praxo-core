#import <Foundation/Foundation.h>
#import "PraxoCorrelation.h"
#import "PraxoCore.h"
#import "PraxoJSON.h"

extern NSDictionary<NSString *, id> *PXRCorrelation05RunScenario(NSString *scenario, NSDictionary *input);

static id Cor05Field(NSDictionary *input, NSString *key) {
    return [input isKindOfClass:[NSDictionary class]] ? input[key] : nil;
}

static id Cor05NonNull(NSDictionary *input, NSString *key) {
    id value = Cor05Field(input, key);
    return value == [NSNull null] ? nil : value;
}

static BOOL Cor05Bool(NSDictionary *input, NSString *key, BOOL fallback) {
    id value = Cor05Field(input, key);
    return PXRIsBooleanValue(value) ? [value boolValue] : fallback;
}

static NSDictionary *Cor05LoadJSON(NSString *path) {
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:&error];
    if (text == nil) return nil;
    id value = nil;
    if (!PXRParseJSONText(text, &value, &error) ||
        ![value isKindOfClass:[NSDictionary class]]) return nil;
    return value;
}

static NSDictionary *Cor05ExecuteCase(NSDictionary *item) {
    NSString *op = Cor05Field(item, @"op");
    id data = Cor05Field(item, @"input");
    NSError *error = nil;
    id result = nil;
    if ([op isEqualToString:@"validate"]) {
        result = PXRCorrelationValidateSnapshot(Cor05Field(data, @"snapshot"),
            Cor05Bool(data, @"untrusted", NO), &error);
    } else if ([op isEqualToString:@"start_run"]) {
        result = PXRCorrelationStartRun(Cor05Field(data, @"parent"), Cor05Field(data, @"run_id"),
            Cor05NonNull(data, @"session_id"), Cor05NonNull(data, @"host"), &error);
    } else if ([op isEqualToString:@"start_action"]) {
        result = PXRCorrelationStartAction(Cor05Field(data, @"snapshot"),
            Cor05Field(data, @"action_id"), &error);
    } else if ([op isEqualToString:@"start_attempt"]) {
        result = PXRCorrelationStartAttempt(Cor05Field(data, @"snapshot"),
            Cor05Field(data, @"attempt_id"), &error);
    } else if ([op isEqualToString:@"authorize_retry"]) {
        result = PXRCorrelationAuthorizeRetry(data, &error);
    } else if ([op isEqualToString:@"resume_run"]) {
        result = PXRCorrelationResumeRun(Cor05Field(data, @"previous"),
            Cor05Field(data, @"new_run_id"), Cor05NonNull(data, @"checkpoint_ref"),
            Cor05Field(data, @"relation"), Cor05NonNull(data, @"host_scope_ref"), &error);
    } else if ([op isEqualToString:@"add_causal_link"]) {
        result = PXRCorrelationAddCausalLink(Cor05Field(data, @"snapshot"),
            Cor05Field(data, @"link"), Cor05Bool(data, @"untrusted", NO), &error);
    } else if ([op isEqualToString:@"add_domain_ref"]) {
        result = PXRCorrelationAddDomainRef(Cor05Field(data, @"snapshot"),
            Cor05Field(data, @"ref"), Cor05Bool(data, @"untrusted", NO), &error);
    } else if ([op isEqualToString:@"resolve_context"]) {
        result = PXRCorrelationResolveContext(Cor05Field(data, @"explicit"),
            Cor05Field(data, @"ambient"), Cor05Bool(data, @"untrusted_explicit", NO), &error);
    } else if ([op isEqualToString:@"project"]) {
        result = PXRCorrelationProject(Cor05Field(data, @"snapshot"),
            Cor05Bool(data, @"include_scope_ref", NO), Cor05Bool(data, @"include_domain_refs", NO), &error);
    } else if ([op isEqualToString:@"validate_traceparent"]) {
        result = PXRCorrelationValidateTraceParent(data, &error);
    } else if ([op isEqualToString:@"format_traceparent"]) {
        id flags = Cor05Field(data, @"flags");
        if (flags == nil) flags = @"01";
        result = PXRCorrelationFormatTraceParent(Cor05Field(data, @"trace_id"),
            Cor05Field(data, @"span_id"), flags, &error);
    } else if ([op isEqualToString:@"validate_tracestate"]) {
        result = PXRCorrelationValidateTraceState(data, &error);
    } else if ([op isEqualToString:@"encode_observation"]) {
        id flags = Cor05Field(data, @"flags");
        if (flags == nil) flags = @"01";
        result = PXRCorrelationEncodeObservation(Cor05Field(data, @"trace_id"),
            Cor05Field(data, @"span_id"), flags, Cor05Field(data, @"tracestate"),
            Cor05Field(data, @"traceparent"), &error);
    } else if ([op isEqualToString:@"decode_observation"]) {
        result = PXRCorrelationDecodeObservation(data, &error);
    } else if ([op isEqualToString:@"encode_envelope"]) {
        result = PXRCorrelationEncodeEnvelope(Cor05Field(data, @"snapshot"), &error);
    } else if ([op isEqualToString:@"decode_envelope"]) {
        result = PXRCorrelationDecodeEnvelope(data, &error);
    } else if ([op isEqualToString:@"encode_worker"]) {
        result = PXRCorrelationEncodeWorker(Cor05Field(data, @"snapshot"), &error);
    } else if ([op isEqualToString:@"decode_worker"]) {
        result = PXRCorrelationDecodeWorker(Cor05Field(data, @"payload"), &error);
    } else if ([op isEqualToString:@"encode_mcp_meta"]) {
        result = PXRCorrelationEncodeMCPMeta(Cor05Field(data, @"snapshot"), &error);
    } else if ([op isEqualToString:@"decode_mcp_meta"]) {
        result = PXRCorrelationDecodeMCPMeta(data, &error);
    } else if ([op isEqualToString:@"adopt_worker_context"]) {
        result = PXRCorrelationAdoptWorkerContext(Cor05Field(data, @"payload"),
            Cor05Field(data, @"local_run_id"), Cor05NonNull(data, @"session_id"),
            Cor05NonNull(data, @"host_scope_ref"), &error);
    } else if ([op isEqualToString:@"adopt_mcp_context"]) {
        result = PXRCorrelationAdoptMCPContext(Cor05Field(data, @"meta"),
            Cor05Field(data, @"local_run_id"), Cor05NonNull(data, @"session_id"),
            Cor05NonNull(data, @"host_scope_ref"), &error);
    } else if ([op isEqualToString:@"map_ref"]) {
        result = PXRCorrelationMapRef(Cor05Field(data, @"product"), Cor05Field(data, @"kind"),
            Cor05Field(data, @"record"), Cor05Bool(data, @"trusted", NO), &error);
    } else if ([op isEqualToString:@"map_nomivela_evidence"]) {
        result = PXRCorrelationMapNomivelaEvidence(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_eidovela_context"]) {
        result = PXRCorrelationMapEidovelaContext(Cor05Field(data, @"record"),
            Cor05Field(data, @"profile"), &error);
    } else if ([op isEqualToString:@"map_symbivela_record"]) {
        result = PXRCorrelationMapSymbivelaRecord(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_rheovela_record"]) {
        result = PXRCorrelationMapRheovelaRecord(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_aegivela_record"]) {
        result = PXRCorrelationMapAegivelaRecord(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_harmovela_envelope"]) {
        result = PXRCorrelationMapHarmovelaEnvelope(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_ontovela_assertion"]) {
        result = PXRCorrelationMapOntovelaAssertion(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_ontovela_effect"]) {
        result = PXRCorrelationMapOntovelaEffect(Cor05Field(data, @"record"), &error);
    } else if ([op isEqualToString:@"map_kelivela_record"]) {
        result = PXRCorrelationMapKelivelaRecord(Cor05Field(data, @"record"), &error);
    }
    if (result == nil) {
        id code = error != nil ? error.userInfo[PXRCodeKey] : @"";
        return @{@"ok": @NO, @"code": code ?: @""};
    }
    return @{@"ok": @YES, @"result": result};
}

void runCorrelation05Tests(NSString *specRoot, void (*check)(BOOL, NSString *)) {
    NSString *contract = [specRoot stringByAppendingPathComponent:@"contract-0.5.0"];
    NSUInteger vectorCount = 0;
    for (NSString *name in @[@"correlation.json", @"propagation.json", @"mapping.json"]) {
        NSDictionary *fixture = Cor05LoadJSON([contract stringByAppendingPathComponent:name]);
        check(fixture != nil && [fixture[@"specVersion"] isEqualToString:@"0.5.0"],
              [@"spec05 fixture " stringByAppendingString:name]);
        for (NSDictionary *item in fixture[@"cases"]) {
            NSDictionary *actual = Cor05ExecuteCase(item);
            NSString *message = [NSString stringWithFormat:@"spec05 %@ %@", name, item[@"id"]];
            BOOL equal = PXRJSONEqual(actual, item[@"expect"]);
            if (!equal) {
                fprintf(stderr, "%s expected %s got %s\n", message.UTF8String,
                        (PXRJSONText(item[@"expect"], nil) ?: @"").UTF8String,
                        (PXRJSONText(actual, nil) ?: @"").UTF8String);
            }
            check(equal, message);
            vectorCount++;
        }
    }
    NSDictionary *cor = Cor05LoadJSON([contract stringByAppendingPathComponent:@"cor.json"]);
    check(cor != nil && [cor[@"specVersion"] isEqualToString:@"0.5.0"], @"spec05 cor fixture");
    NSUInteger corCount = 0;
    for (NSDictionary *item in cor[@"cases"]) {
        NSDictionary *input = item[@"input"] ?: @{};
        NSDictionary *actual = PXRCorrelation05RunScenario(item[@"scenario"], input);
        NSString *message = [NSString stringWithFormat:@"spec05 cor %@", item[@"id"]];
        BOOL equal = PXRJSONEqual(actual, item[@"expect"]);
        if (!equal) {
            fprintf(stderr, "%s expected %s got %s\n", message.UTF8String,
                    (PXRJSONText(item[@"expect"], nil) ?: @"").UTF8String,
                    (PXRJSONText(actual, nil) ?: @"").UTF8String);
        }
        check(equal, message);
        corCount++;
    }
    check(vectorCount == 56 && corCount == 24, @"spec05 fixture counts");
    if (vectorCount == 56 && corCount == 24) {
        printf("SPEC05-OBJC-PASS vectors=56 cor=24\n");
    }
}

