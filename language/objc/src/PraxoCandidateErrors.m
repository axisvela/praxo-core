#import "PraxoCandidate.h"

NSString *const PXRCandidateErrorDomain = @"io.axisvela.praxo.candidate";
NSString *const PXRCandidateCategoryKey = @"io.axisvela.praxo.category";
NSString *const PXRCandidateOperationKey = @"io.axisvela.praxo.operation";

static BOOL PXRListContains(NSArray *values, NSString *value) {
    for (NSString *candidate in values) {
        if ([candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
}

static NSDictionary<NSString *, NSArray *> *PXRBoundaryTable(void) {
    static NSDictionary<NSString *, NSArray *> *table = nil;
    if (table == nil) {
        table = @{
            @"run.validate.model": @[@"AGENT_MODEL_REQUIRED", @"configuration", @"run.validate"],
            @"run.validate.policy": @[@"AGENT_POLICY_REQUIRED", @"configuration", @"run.validate"],
            @"run.validate.scope": @[@"AGENT_TOOL_SCOPE_REQUIRED", @"configuration", @"run.validate"],
            @"run.validate.options": @[@"AGENT_INVALID_OPTIONS", @"configuration", @"run.validate"],
            @"policy.authorize": @[@"AGENT_POLICY_FAILED", @"governance", @"policy.authorize"],
            @"model.generate": @[@"AGENT_MODEL_FAILED", @"model", @"model.generate"],
            @"model.stream": @[@"AGENT_MODEL_FAILED", @"model", @"model.stream"],
            @"model.unsupported": @[@"MODEL_OPERATION_UNSUPPORTED", @"model", @"model.stream"],
            @"model.invalid-response": @[@"MODEL_RESPONSE", @"model", @"model.generate"],
            @"tool.resolve": @[@"TOOL_NOT_FOUND", @"tool", @"tool.resolve"],
            @"tool.invoke": @[@"TOOL_INVOCATION_FAILED", @"tool", @"tool.invoke"],
            @"tool.result": @[@"TOOL_RESULT", @"tool", @"tool.result"],
            @"approval.decide": @[@"AGENT_INTERRUPT_UNHANDLED", @"configuration", @"approval.decide"],
            @"hook.invoke": @[@"HOOK_FAILED", @"internal", @"hook.invoke"],
            @"middleware.invoke": @[@"MIDDLEWARE_FAILED", @"internal", @"middleware.invoke"],
            @"sink.emit": @[@"SINK_DELIVERY_FAILED", @"transport", @"sink.emit"],
            @"stream.deliver": @[@"STREAM_DELIVERY_FAILED", @"transport", @"stream.deliver"],
            @"run.cleanup": @[@"EXECUTION_CLEANUP_FAILED", @"lifecycle", @"run.cleanup"],
            @"run.execute": @[@"EXECUTION_INTERNAL", @"internal", @"run.execute"],
        };
    }
    return table;
}

static NSDictionary<NSString *, NSArray *> *PXRKnownCodes(void) {
    static NSDictionary<NSString *, NSArray *> *table = nil;
    if (table == nil) {
        table = @{
            @"AGENT_MODEL_REQUIRED": @[@"configuration", @"run.validate"],
            @"AGENT_POLICY_REQUIRED": @[@"configuration", @"run.validate"],
            @"AGENT_TOOL_SCOPE_REQUIRED": @[@"configuration", @"run.validate"],
            @"AGENT_INVALID_OPTIONS": @[@"configuration", @"run.validate"],
            @"AGENT_POLICY_DENIED": @[@"governance", @"policy.authorize"],
            @"AGENT_TOOL_NOT_ALLOWED": @[@"governance", @"tool.authorize"],
            @"AGENT_TOOL_NOT_SELECTED": @[@"governance", @"tool.authorize"],
            @"AGENT_INTERRUPT_UNHANDLED": @[@"configuration", @"approval.decide"],
            @"AGENT_INTERRUPT_DECISION_INVALID": @[@"governance", @"approval.decide"],
            @"AGENT_APPROVAL_DENIED": @[@"governance", [NSNull null],
                                        @[@"approval.decide", @"tool.authorize"]],
            @"AGENT_MAX_STEPS": @[@"resource", @"run.execute"],
            @"AGENT_MAX_TOKENS": @[@"resource", @"run.execute"],
            @"AGENT_CONTEXT_BUDGET": @[@"resource", @"context.prepare"],
            @"AGENT_TOOL_CALL_LIMIT": @[@"resource", @"tool.invoke"],
            @"AGENT_MODEL_CALL_LIMIT": @[@"resource", [NSNull null],
                                         @[@"model.generate", @"model.stream"]],
            @"AGENT_CANCELLED": @[@"lifecycle", [NSNull null],
                                  @[@"run.execute", @"model.generate", @"model.stream", @"tool.invoke"]],
            @"AGENT_DEADLINE_EXCEEDED": @[@"lifecycle", [NSNull null],
                                          @[@"run.execute", @"model.generate", @"model.stream", @"tool.invoke"]],
            @"AGENT_ABORTED": @[@"lifecycle", @"run.execute"],
            @"AGENT_MIDDLEWARE": @[@"internal", @"middleware.invoke"],
            @"AGENT_STREAM": @[@"lifecycle", [NSNull null],
                               @[@"model.stream", @"stream.deliver"]],
            @"AGENT_STRUCTURED_OUTPUT": @[@"model", [NSNull null],
                                          @[@"model.generate", @"model.stream", @"middleware.invoke"]],
            @"TOOL_NOT_FOUND": @[@"tool", @"tool.resolve"],
            @"TOOL_RESULT": @[@"tool", @"tool.result"],
            @"TOOL_ARGUMENTS_INVALID": @[@"tool", @"tool.validate"],
            @"TOOL_INVOCATION_FAILED": @[@"tool", @"tool.invoke"],
            @"MODEL_CONFIG": @[@"configuration", @"run.validate"],
            @"MODEL_HTTP": @[@"transport", [NSNull null],
                             @[@"model.generate", @"model.stream"]],
            @"MODEL_RESPONSE": @[@"model", [NSNull null],
                                 @[@"model.generate", @"model.stream"]],
            @"MODEL_STREAM": @[@"model", @"model.stream"],
            @"MODEL_OPERATION_UNSUPPORTED": @[@"model", [NSNull null],
                                              @[@"model.generate", @"model.stream"]],
            @"AGENT_MODEL_FAILED": @[@"model", [NSNull null],
                                     @[@"model.generate", @"model.stream"]],
            @"POLICY_ERROR": @[@"governance", [NSNull null],
                               @[@"policy.authorize", @"run.validate"]],
            @"PRAXO_ERROR": @[@"internal", @"run.execute"],
            @"MIDDLEWARE_FAILED": @[@"internal", @"middleware.invoke"],
            @"HOOK_FAILED": @[@"internal", @"hook.invoke"],
            @"SINK_DELIVERY_FAILED": @[@"transport", @"sink.emit"],
            @"STREAM_DELIVERY_FAILED": @[@"transport", @"stream.deliver"],
            @"EXECUTION_CLEANUP_FAILED": @[@"lifecycle", @"run.cleanup"],
            @"EXECUTION_INTERNAL": @[@"internal", @"run.execute"],
        };
    }
    return table;
}

static NSError *PXRExecutionErrorWith(NSString *code,
                                      NSString *category,
                                      NSString *operation,
                                      NSError *cause) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[PXRCodeKey] = code ?: @"";
    userInfo[PXRCandidateCategoryKey] = category ?: @"";
    userInfo[PXRCandidateOperationKey] = operation ?: @"";
    userInfo[NSLocalizedDescriptionKey] = code ?: @"";
    if (cause != nil) {
        userInfo[NSUnderlyingErrorKey] = cause;
    }
    return [NSError errorWithDomain:PXRCandidateErrorDomain code:1 userInfo:userInfo];
}

BOOL PXRExecutionBoundaryExists(NSString *boundary) {
    return boundary != nil && PXRBoundaryTable()[boundary] != nil;
}

NSError *PXRExecutionFailureAtBoundary(NSString *boundary, NSError *cause) {
    NSArray *entry = boundary != nil ? PXRBoundaryTable()[boundary] : nil;
    if (entry == nil) {
        return nil;
    }
    return PXRExecutionErrorWith(entry[0], entry[1], entry[2], cause);
}

BOOL PXRIsExecutionFailure(NSError *error) {
    return error != nil && [error.domain isEqualToString:PXRCandidateErrorDomain];
}

NSError *PXRExecutionClassify(NSError *error, NSString *boundary) {
    if (PXRIsExecutionFailure(error)) {
        return error;
    }
    if (error != nil && [error.domain isEqualToString:PXRCoreErrorDomain]) {
        NSString *code = PXRCodeFromError(error);
        NSArray *entry = PXRKnownCodes()[code];
        if (entry != nil) {
            NSString *category = entry[0];
            id owner = entry[1];
            NSString *operation = [owner isKindOfClass:[NSString class]] ? owner : nil;
            if (operation == nil) {
                NSArray *boundaryEntry = boundary != nil ? PXRBoundaryTable()[boundary] : nil;
                NSString *boundaryOperation =
                    boundaryEntry != nil && [boundaryEntry[2] isKindOfClass:[NSString class]]
                        ? boundaryEntry[2] : nil;
                id operationsValue = entry.count > 2 ? entry[2] : nil;
                NSArray *operations = [operationsValue isKindOfClass:[NSArray class]]
                    ? operationsValue : nil;
                if (operations != nil && boundaryOperation != nil &&
                    PXRListContains(operations, boundaryOperation)) {
                    operation = boundaryOperation;
                } else if (operations.count > 0) {
                    operation = operations[0];
                }
            }
            return PXRExecutionErrorWith(code, category, operation ?: @"run.execute", error);
        }
    }
    NSArray *entry = boundary != nil ? PXRBoundaryTable()[boundary] : nil;
    if (entry != nil) {
        return PXRExecutionErrorWith(entry[0], entry[1], entry[2], error);
    }
    return PXRExecutionErrorWith(@"EXECUTION_INTERNAL", @"internal", @"run.execute", error);
}

NSDictionary<NSString *, id> *PXRExecutionProjection(NSError *error) {
    if (PXRIsExecutionFailure(error)) {
        return @{@"code": PXRCodeFromError(error) ?: @"",
                 @"category": error.userInfo[PXRCandidateCategoryKey] ?: @"",
                 @"operation": error.userInfo[PXRCandidateOperationKey] ?: @""};
    }
    if (error != nil && [error.domain isEqualToString:PXRCoreErrorDomain]) {
        NSString *code = PXRCodeFromError(error);
        NSArray *entry = PXRKnownCodes()[code];
        if (entry != nil && [entry[1] isKindOfClass:[NSString class]]) {
            return @{@"code": code, @"category": entry[0], @"operation": entry[1]};
        }
    }
    return @{@"code": @"EXECUTION_INTERNAL",
             @"category": @"internal",
             @"operation": @"run.execute"};
}

NSString *PXRExecutionCategory(NSError *error) {
    return PXRIsExecutionFailure(error) ? error.userInfo[PXRCandidateCategoryKey] : nil;
}

NSString *PXRExecutionOperation(NSError *error) {
    return PXRIsExecutionFailure(error) ? error.userInfo[PXRCandidateOperationKey] : nil;
}

NSDictionary<NSString *, NSString *> *PXRCandidateMetricLabels(
    NSDictionary<NSString *, id> *labels, NSError **error) {
    NSSet<NSString *> *allowed = [NSSet setWithArray:@[@"code", @"category", @"operation"]];
    for (NSString *key in labels) {
        if (![allowed containsObject:key]) {
            if (error != NULL) {
                *error = PXRCoreError(@"AGENT_INVALID_OPTIONS",
                                      [@"unbounded metric label: " stringByAppendingString:key]);
            }
            return nil;
        }
    }
    id code = labels[@"code"];
    id category = labels[@"category"];
    id operation = labels[@"operation"];
    if (![code isKindOfClass:[NSString class]] ||
        ![category isKindOfClass:[NSString class]] ||
        ![operation isKindOfClass:[NSString class]]) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS", @"missing metric label");
        }
        return nil;
    }
    NSArray *entry = PXRKnownCodes()[code];
    if (entry == nil) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS", @"unknown metric code");
        }
        return nil;
    }
    if (![entry[0] isEqualToString:category]) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS", @"metric category mismatch");
        }
        return nil;
    }
    id owner = entry[1];
    BOOL valid = NO;
    if ([owner isKindOfClass:[NSString class]]) {
        valid = [owner isEqualToString:operation];
    } else if (entry.count > 2 && [entry[2] isKindOfClass:[NSArray class]]) {
        valid = PXRListContains(entry[2], operation);
    }
    if (!valid) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS", @"metric operation mismatch");
        }
        return nil;
    }
    return @{@"code": code, @"category": category, @"operation": operation};
}
