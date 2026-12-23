#import <Foundation/Foundation.h>

#import "PraxoPortableShared.h"

void runPortableSharedHintsAndInstallerTests(void (*check)(BOOL, NSString *));

static NSData *PSReadData(NSString *path) {
    return [NSData dataWithContentsOfFile:path];
}

static NSDictionary *PSReadJSON(NSString *path) {
    NSData *data = PSReadData(path);
    if (data == nil) {
        return nil;
    }
    NSString *text = [[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding];
    id value = nil;
    if (text == nil || !PXRParseJSONText(text, &value, nil)
        || ![value isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    return value;
}

static NSString *PSRepoRoot(void) {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *current = [manager currentDirectoryPath];
    for (NSInteger depth = 0; depth < 12; depth++) {
        NSString *marker =
            [current stringByAppendingPathComponent:@"spec/SPEC_VERSION"];
        if ([manager fileExistsAtPath:marker]) {
            return current;
        }
        NSString *parent = [current stringByDeletingLastPathComponent];
        if (parent.length == 0 || [parent isEqualToString:current]) {
            break;
        }
        current = parent;
    }
    NSString *source = [NSString stringWithUTF8String:__FILE__];
    current = [source stringByDeletingLastPathComponent];
    for (NSInteger depth = 0; depth < 12; depth++) {
        NSString *marker =
            [current stringByAppendingPathComponent:@"spec/SPEC_VERSION"];
        if ([manager fileExistsAtPath:marker]) {
            return current;
        }
        NSString *parent = [current stringByDeletingLastPathComponent];
        if (parent.length == 0 || [parent isEqualToString:current]) {
            break;
        }
        current = parent;
    }
    return nil;
}

static NSString *PSProposal(NSString *root) {
    return [root stringByAppendingPathComponent:
        @"spec/proposals/portable-config"];
}

static BOOL PSHasDiagnostic(NSArray<PXRPortableSharedDiagnostic *> *diagnostics,
                            NSString *stage,
                            NSString *code) {
    for (PXRPortableSharedDiagnostic *diagnostic in diagnostics) {
        if ([diagnostic.stage isEqualToString:stage]
            && [diagnostic.code isEqualToString:code]) {
            return YES;
        }
    }
    return NO;
}

static void PSTestManifest(NSString *root, void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSArray *names = @[@"manifest.json", @"mcp-manifest.json"];
    for (NSString *name in names) {
        NSDictionary *manifest = PSReadJSON(
            [proposal stringByAppendingPathComponent:
                [@"fixtures/" stringByAppendingString:name]]);
        check(manifest != nil, @"portable shared manifest loads");
        NSArray *cases = manifest[@"cases"];
        check([cases isKindOfClass:[NSArray class]] && cases.count > 0,
              @"portable shared manifest has cases");
        for (NSDictionary *entry in cases) {
            NSString *file = entry[@"file"];
            BOOL valid = [entry[@"valid"] boolValue];
            BOOL allow = [entry[@"hostAllowNoPolicy"] boolValue];
            NSData *data = PSReadData([proposal stringByAppendingPathComponent:file]);
            check(data != nil,
                  [@"portable shared fixture readable: " stringByAppendingString:file]);
            NSArray<PXRPortableSharedDiagnostic *> *diagnostics =
                PXRPortableSharedValidateData(data, allow);
            if (valid) {
                check(diagnostics.count == 0,
                      [@"portable shared valid fixture: "
                          stringByAppendingString:file]);
                continue;
            }
            check(diagnostics.count > 0,
                  [@"portable shared rejected fixture: "
                      stringByAppendingString:file]);
            for (PXRPortableSharedDiagnostic *diagnostic in diagnostics) {
                check(diagnostic.stage.length > 0 && diagnostic.code.length > 0
                          && diagnostic.path.length > 0,
                      [@"portable shared diagnostic fields: "
                          stringByAppendingString:file]);
            }
            for (NSDictionary *expect in entry[@"expect"]) {
                check(PSHasDiagnostic(diagnostics, expect[@"stage"], expect[@"code"]),
                      [NSString stringWithFormat:@"%@ expects %@/%@", file,
                       expect[@"stage"], expect[@"code"]]);
            }
        }
    }
}

static void PSTestValidRun(NSString *root, void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:@"example.catalog-read.json"]);
    __block NSUInteger toolCalls = 0;
    PXRModelGenerate model = PXRModelCreateScripted(@[
        PXRResponseCreate(
            PXRMessageAssistant(@"", @[PXRToolCallCreate(@"call-1",
                                                         @"catalog.lookup",
                                                         @{})]),
            PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                          PXRUsageCreate(0, 0)),
    ]);
    NSDictionary *tool = PXRToolCreate(
        @"catalog.lookup", @"lookup",
        ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments;
            (void)error;
            toolCalls++;
            return @"ok";
        });
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        return model;
    };
    bindings.tool = ^NSDictionary<NSString *, id> *(NSString *name,
                                                    NSString *binding) {
        (void)name;
        (void)binding;
        return tool;
    };
    bindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        return ^id(NSDictionary<NSString *, id> *action) {
            (void)action;
            return PXRDecisionCreate(YES, @"ok");
        };
    };
    bindings.capabilities = @[@"final-tool-reauthorization"];

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(result.ok, @"portable shared valid load");
    check([result.options[@"maxSteps"] integerValue] == 8,
          @"portable shared default max steps");
    check([result.options[@"requirePolicy"] boolValue],
          @"portable shared requires policy");
    check([result.options[@"requireToolScope"] boolValue],
          @"portable shared requires tool scope");
    check([result.options[@"allowedTools"] isEqual:@[@"catalog.lookup"]],
          @"portable shared named scope");
    check([result.options[@"tools"] count] == 1,
          @"portable shared binds declared tool");

    NSError *error = nil;
    NSDictionary *run = PXRAgentRun(result.options,
                                    PXRSessionCreate(@"s1", @[]),
                                    @"go", &error);
    check(run != nil && error == nil,
          @"portable shared governed agent runs");
    check([[run[@"output"] description] isEqualToString:@"done"],
          @"portable shared agent output");
    check(toolCalls == 1, @"portable shared tool runs once");
}

static void PSTestPolicyDenial(NSString *root,
                               void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:@"example.catalog-read.json"]);
    __block NSUInteger toolCalls = 0;
    PXRModelGenerate model = PXRModelCreateScripted(@[
        PXRResponseCreate(
            PXRMessageAssistant(@"", @[PXRToolCallCreate(@"call-1",
                                                         @"catalog.lookup",
                                                         @{})]),
            PXRUsageCreate(0, 0)),
    ]);
    NSDictionary *tool = PXRToolCreate(
        @"catalog.lookup", @"lookup",
        ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments;
            (void)error;
            toolCalls++;
            return @"ok";
        });
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        return model;
    };
    bindings.tool = ^NSDictionary<NSString *, id> *(NSString *name,
                                                    NSString *binding) {
        (void)name;
        (void)binding;
        return tool;
    };
    bindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        return ^id(NSDictionary<NSString *, id> *action) {
            BOOL denyTool = [action[@"kind"] isEqualToString:@"tool.invoke"];
            return PXRDecisionCreate(!denyTool, denyTool ? @"denied" : @"ok");
        };
    };
    bindings.capabilities = @[@"final-tool-reauthorization"];

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(result.ok, @"portable shared denial load");
    NSError *error = nil;
    NSDictionary *run = PXRAgentRun(result.options,
                                    PXRSessionCreate(@"s1", @[]),
                                    @"go", &error);
    check(run == nil, @"portable shared policy denial rejects run");
    check([PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_DENIED"],
          @"portable shared policy denial code");
    check(toolCalls == 0, @"portable shared denial invokes no tool");
}

static void PSTestRejectedDoesNotBind(NSString *root,
                                      void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:
            @"semantics/missing-policy.json"]);
    __block NSUInteger modelCalls = 0;
    __block NSUInteger toolCalls = 0;
    __block NSUInteger policyCalls = 0;
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        modelCalls++;
        return PXRModelCreateStatic(@"unused");
    };
    bindings.tool = ^NSDictionary<NSString *, id> *(NSString *name,
                                                    NSString *binding) {
        (void)name;
        (void)binding;
        toolCalls++;
        return PXRToolCreate(@"catalog.lookup", @"lookup",
                             ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments;
            (void)error;
            return @{};
        });
    };
    bindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        policyCalls++;
        return ^id(NSDictionary<NSString *, id> *action) {
            (void)action;
            return PXRDecisionCreate(YES, @"ok");
        };
    };

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(!result.ok, @"portable shared rejected definition fails");
    check(PSHasDiagnostic(result.diagnostics, @"semantics",
                          @"CONFIG_POLICY_REQUIRED"),
          @"portable shared missing policy diagnostic");
    check(modelCalls == 0 && toolCalls == 0 && policyCalls == 0,
          @"portable shared rejected definition calls no factory");
}

static void PSTestContractAndCeiling(NSString *root,
                                     void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:@"example.catalog-read.json"]);
    NSString *text = [[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding];
    __block NSUInteger modelCalls = 0;
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        modelCalls++;
        return PXRModelCreateStatic(@"unused");
    };

    NSString *unsupported =
        [text stringByReplacingOccurrencesOfString:@"0.3.0" withString:@"9.9.9"];
    NSData *unsupportedData =
        [unsupported dataUsingEncoding:NSUTF8StringEncoding];
    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(unsupportedData, bindings, nil);
    check(!result.ok, @"portable shared unsupported contract fails");
    check(PSHasDiagnostic(result.diagnostics, @"assembly",
                          @"CONFIG_CONTRACT_UNSUPPORTED"),
          @"portable shared contract diagnostic");
    check(modelCalls == 0, @"portable shared contract failure binds nothing");

    PXRPortableSharedOptions *options =
        [[PXRPortableSharedOptions alloc] init];
    options.maxStepsCeiling = 4;
    result = PXRPortableSharedLoadData(data, bindings, options);
    check(!result.ok, @"portable shared max steps ceiling fails");
    check(PSHasDiagnostic(result.diagnostics, @"assembly",
                          @"CONFIG_MAX_STEPS_CEILING"),
          @"portable shared ceiling diagnostic");
    check(modelCalls == 0, @"portable shared ceiling binds nothing");
}

static void PSTestInputBounds(void (*check)(BOOL, NSString *)) {
    NSMutableData *large =
        [NSMutableData dataWithLength:PXRPortableSharedMaxInputBytes + 1];
    memset(large.mutableBytes, ' ', large.length);
    NSArray<PXRPortableSharedDiagnostic *> *diagnostics =
        PXRPortableSharedValidateData(large, NO);
    check(diagnostics.count == 1
              && [diagnostics.firstObject.code
                     isEqualToString:@"CONFIG_INPUT_TOO_LARGE"],
          @"portable shared input too large");

    NSMutableString *deep = [NSMutableString string];
    for (NSInteger index = 0; index <= PXRPortableSharedMaxDepth; index++) {
        [deep appendString:@"["];
    }
    for (NSInteger index = 0; index <= PXRPortableSharedMaxDepth; index++) {
        [deep appendString:@"]"];
    }
    diagnostics = PXRPortableSharedValidateText(deep, NO);
    check(diagnostics.count == 1
              && [diagnostics.firstObject.code
                     isEqualToString:@"CONFIG_INPUT_TOO_DEEP"],
          @"portable shared input too deep");
}

static void PSTestNoPolicyOptIn(NSString *root,
                                void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:@"semantics/no-policy.json"]);
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        return PXRModelCreateStatic(@"unused");
    };

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(!result.ok, @"portable shared no-policy rejected by default");
    check(PSHasDiagnostic(result.diagnostics, @"semantics",
                          @"CONFIG_POLICY_NOT_PERMITTED"),
          @"portable shared no-policy diagnostic");

    PXRPortableSharedOptions *options =
        [[PXRPortableSharedOptions alloc] init];
    options.hostAllowNoPolicy = YES;
    result = PXRPortableSharedLoadData(data, bindings, options);
    check(result.ok, @"portable shared host permits no policy");
    check([result.options[@"maxSteps"] integerValue] == 8,
          @"portable shared no-policy max steps");
    check(![result.options[@"requirePolicy"] boolValue],
          @"portable shared no-policy does not require policy");
    check([result.options[@"requireToolScope"] boolValue],
          @"portable shared no-policy still requires scope");
    check([result.options[@"tools"] count] == 0,
          @"portable shared none scope binds no tool");
    check([result.options[@"allowedTools"]
              isEqual:@[PXRPortableSharedEmptyScopeSentinel]],
          @"portable shared none scope uses sentinel");
}

static void PSTestCapabilities(NSString *root,
                               void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:@"example.catalog-read.json"]);
    __block NSUInteger modelCalls = 0;
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        modelCalls++;
        return PXRModelCreateStatic(@"unused");
    };
    bindings.capabilities = @[];
    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(!result.ok, @"portable shared missing capability fails");
    check(PSHasDiagnostic(result.diagnostics, @"assembly",
                          @"CONFIG_CAPABILITY_UNSUPPORTED"),
          [NSString stringWithFormat:
              @"portable shared capability diagnostic %@/%@",
              result.diagnostics.firstObject.stage,
              result.diagnostics.firstObject.code]);
    check(modelCalls == 0,
          [NSString stringWithFormat:
              @"portable shared capability failure binds nothing (%lu)",
              (unsigned long)modelCalls]);
}

static void PSTestExtensions(NSString *root, void (*check)(BOOL, NSString *)) {
    NSString *proposal = PSProposal(root);
    NSData *data = PSReadData(
        [proposal stringByAppendingPathComponent:
            @"valid/with-extensions.json"]);
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        return PXRModelCreateStatic(@"unused");
    };
    bindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        return ^id(NSDictionary<NSString *, id> *action) {
            (void)action;
            return PXRDecisionCreate(YES, @"ok");
        };
    };

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(!result.ok, @"portable shared required extension unsupported fails");
    check(PSHasDiagnostic(result.diagnostics, @"semantics",
                          @"CONFIG_EXTENSION_UNSUPPORTED"),
          @"portable shared extension diagnostic");

    bindings.extensionSupported = ^BOOL(NSString *identifier) {
        return [identifier isEqualToString:@"middleware.pii-redaction.v1"];
    };
    result = PXRPortableSharedLoadData(data, bindings, nil);
    check(result.ok, @"portable shared supported extension loads");
    check([result.extensions isEqual:@[@"middleware.pii-redaction.v1"]],
          @"portable shared resolves extension");
    check([result.skippedExtensions isEqual:@[@"memory.vector.v1"]],
          @"portable shared skips optional extension");
}

void runPortableSharedTests(void (*check)(BOOL, NSString *)) {
    NSString *root = PSRepoRoot();
    check(root != nil, @"portable shared finds repository root");
    if (root == nil) {
        return;
    }
    PSTestManifest(root, check);
    PSTestValidRun(root, check);
    PSTestPolicyDenial(root, check);
    PSTestRejectedDoesNotBind(root, check);
    PSTestContractAndCeiling(root, check);
    PSTestInputBounds(check);
    PSTestNoPolicyOptIn(root, check);
    PSTestCapabilities(root, check);
    PSTestExtensions(root, check);
    runPortableSharedHintsAndInstallerTests(check);
}
