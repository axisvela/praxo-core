#import <Foundation/Foundation.h>

#import "PraxoPortableShared.h"

static NSData *PSIData(NSString *path) {
    return [NSData dataWithContentsOfFile:path];
}

static NSString *PSIRepoRoot(void) {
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
    current = [[NSString stringWithUTF8String:__FILE__]
        stringByDeletingLastPathComponent];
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

static NSString *PSIProposal(NSString *root) {
    return [root stringByAppendingPathComponent:
        @"spec/proposals/portable-config"];
}

static BOOL PSIHasDiagnostic(NSArray<PXRPortableSharedDiagnostic *> *diagnostics,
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

static PXRPortableSharedBindings *PSIBaseBindings(void) {
    PXRPortableSharedBindings *bindings =
        [[PXRPortableSharedBindings alloc] init];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        return PXRModelCreateStatic(@"unused");
    };
    bindings.tool = ^NSDictionary<NSString *, id> *(NSString *name,
                                                    NSString *binding) {
        (void)binding;
        return PXRToolCreate(name, name,
            ^id(NSDictionary *arguments, NSError **error) {
                (void)error;
                return arguments;
            });
    };
    bindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        return ^id(NSDictionary<NSString *, id> *action) {
            (void)action;
            return PXRDecisionCreate(YES, @"ok");
        };
    };
    return bindings;
}

static void PSITestModelHints(NSString *root, void (*check)(BOOL, NSString *)) {
    NSData *data = PSIData([PSIProposal(root)
        stringByAppendingPathComponent:@"example.catalog-read.json"]);
    __block NSUInteger fallbackCalls = 0;
    __block PXRPortableSharedModelHints *captured = nil;
    PXRPortableSharedBindings *bindings = PSIBaseBindings();
    bindings.capabilities = @[@"final-tool-reauthorization"];
    bindings.model = ^PXRModelGenerate(NSString *adapter, NSString *modelId) {
        (void)adapter;
        (void)modelId;
        fallbackCalls++;
        return PXRModelCreateStatic(@"unused");
    };
    bindings.modelWithHints =
        ^PXRModelGenerate(NSString *adapter, NSString *modelId,
                          PXRPortableSharedModelHints *hints) {
        (void)adapter;
        (void)modelId;
        captured = hints;
        return PXRModelCreateStatic(@"unused");
    };

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(result.ok, @"portable shared hints load");
    check(fallbackCalls == 0, @"portable shared hints replace fallback");
    check(captured != nil, @"portable shared hints forwarded");
    if (captured == nil) {
        return;
    }
    check([captured.baseURL isEqualToString:@"https://models.example.com/v1"],
          @"portable shared base url hint");
    check([captured.credentialEnv isEqualToString:@"PRAXO_API_KEY"],
          @"portable shared credential env hint");
    check([captured.timeoutMs integerValue] == 30000,
          @"portable shared timeout hint");
}

static void PSITestInstallerOrder(NSString *root,
                                  void (*check)(BOOL, NSString *)) {
    NSData *data = PSIData([PSIProposal(root)
        stringByAppendingPathComponent:@"valid/with-extensions.json"]);
    NSMutableArray<NSString *> *events = [NSMutableArray array];
    PXRPortableSharedBindings *bindings = PSIBaseBindings();
    bindings.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)config;
        [events addObject:[@"plan:" stringByAppendingString:identifier]];
        PXRPortableSharedExtensionPlan *plan =
            [[PXRPortableSharedExtensionPlan alloc] init];
        plan.identifier = identifier;
        plan.version = @"1.0.0";
        plan.digest = @"sha256:test";
        return plan;
    };
    bindings.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [events addObject:[@"install:" stringByAppendingString:plan.identifier]];
        return YES;
    };
    bindings.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [events addObject:
            [@"activate:" stringByAppendingString:plan.identifier]];
        return YES;
    };
    bindings.extensionCleanup =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [events addObject:
            [@"cleanup:" stringByAppendingString:plan.identifier]];
        return YES;
    };

    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, bindings, nil);
    check(result.ok, @"portable shared installer load");
    check(result.extensions.count == 2, @"portable shared installer resolves");
    NSArray<NSString *> *expected = @[
        @"plan:middleware.pii-redaction.v1",
        @"plan:memory.vector.v1",
        @"install:middleware.pii-redaction.v1",
        @"activate:middleware.pii-redaction.v1",
        @"install:memory.vector.v1",
        @"activate:memory.vector.v1",
    ];
    check([events isEqual:expected], @"portable shared plan/install/activate order");

    NSMutableArray<NSString *> *cleanupEvents = [NSMutableArray array];
    PXRPortableSharedBindings *failing = PSIBaseBindings();
    failing.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)config;
        PXRPortableSharedExtensionPlan *plan =
            [[PXRPortableSharedExtensionPlan alloc] init];
        plan.identifier = identifier;
        return plan;
    };
    failing.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        return ![plan.identifier isEqualToString:@"memory.vector.v1"];
    };
    failing.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    failing.extensionCleanup =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [cleanupEvents addObject:plan.identifier];
        return YES;
    };
    PXRPortableSharedResult *failed =
        PXRPortableSharedLoadData(data, failing, nil);
    check(!failed.ok, @"portable shared failed extension rejects");
    check([cleanupEvents isEqual:@[@"middleware.pii-redaction.v1"]],
          @"portable shared failure cleans up activated value");
}

static void PSITestRequiredOptional(NSString *root,
                                    void (*check)(BOOL, NSString *)) {
    NSData *data = PSIData([PSIProposal(root)
        stringByAppendingPathComponent:@"valid/with-extensions.json"]);

    PXRPortableSharedBindings *required = PSIBaseBindings();
    required.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)identifier;
        (void)config;
        return nil;
    };
    required.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    required.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    PXRPortableSharedResult *result =
        PXRPortableSharedLoadData(data, required, nil);
    check(!result.ok, @"portable shared required plan failure fails");
    check(PSIHasDiagnostic(result.diagnostics, @"semantics",
                           @"CONFIG_EXTENSION_UNSUPPORTED"),
          @"portable shared required plan diagnostic");

    NSMutableArray<NSString *> *events = [NSMutableArray array];
    PXRPortableSharedBindings *optional = PSIBaseBindings();
    optional.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)config;
        if ([identifier isEqualToString:@"memory.vector.v1"]) {
            return nil;
        }
        PXRPortableSharedExtensionPlan *plan =
            [[PXRPortableSharedExtensionPlan alloc] init];
        plan.identifier = identifier;
        return plan;
    };
    optional.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [events addObject:[@"install:" stringByAppendingString:plan.identifier]];
        return YES;
    };
    optional.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        [events addObject:
            [@"activate:" stringByAppendingString:plan.identifier]];
        return YES;
    };
    result = PXRPortableSharedLoadData(data, optional, nil);
    check(result.ok, @"portable shared optional plan failure skips");
    check([result.extensions isEqual:@[@"middleware.pii-redaction.v1"]],
          @"portable shared optional keeps required");
    check([result.skippedExtensions isEqual:@[@"memory.vector.v1"]],
          @"portable shared optional records skipped");
    check([events isEqual:@[@"install:middleware.pii-redaction.v1",
                            @"activate:middleware.pii-redaction.v1"]],
          @"portable shared optional installs only resolved");

    PXRPortableSharedBindings *broken = PSIBaseBindings();
    broken.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)config;
        PXRPortableSharedExtensionPlan *plan =
            [[PXRPortableSharedExtensionPlan alloc] init];
        plan.identifier = identifier;
        return plan;
    };
    broken.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return NO;
    };
    broken.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    result = PXRPortableSharedLoadData(data, broken, nil);
    check(!result.ok, @"portable shared install failure fails");
    check(PSIHasDiagnostic(result.diagnostics, @"assembly",
                           @"CONFIG_EXTENSION_UNRESOLVED"),
          @"portable shared install failure diagnostic");

    PXRPortableSharedBindings *mismatch = PSIBaseBindings();
    mismatch.extensionPlan =
        ^PXRPortableSharedExtensionPlan *(NSString *identifier,
                                          NSDictionary<NSString *, id> *config) {
        (void)identifier;
        (void)config;
        PXRPortableSharedExtensionPlan *plan =
            [[PXRPortableSharedExtensionPlan alloc] init];
        plan.identifier = @"other.extension.v1";
        return plan;
    };
    mismatch.extensionInstall =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    mismatch.extensionActivate =
        ^BOOL(PXRPortableSharedExtensionPlan *plan) {
        (void)plan;
        return YES;
    };
    result = PXRPortableSharedLoadData(data, mismatch, nil);
    check(!result.ok, @"portable shared plan id mismatch fails");
    check(PSIHasDiagnostic(result.diagnostics, @"assembly",
                           @"CONFIG_EXTENSION_UNRESOLVED"),
          @"portable shared plan id mismatch diagnostic");
}

void runPortableSharedHintsAndInstallerTests(void (*check)(BOOL, NSString *)) {
    NSString *root = PSIRepoRoot();
    check(root != nil, @"portable shared installer finds repository root");
    if (root == nil) {
        return;
    }
    PSITestModelHints(root, check);
    PSITestInstallerOrder(root, check);
    PSITestRequiredOptional(root, check);
}
