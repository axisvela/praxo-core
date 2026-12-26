#import "PraxoContract04Internal.h"

NSString *const PXRContract04SpecVersion = @"0.4.0";
NSString *const PXRContract04SDKVersion = @"0.21.0";
NSString *const PXRContract04DelegationOutcomeKey = @"io.axisvela.praxo.delegation04.outcome";
NSString *const PXRContract04SourceFileKey = @"io.axisvela.praxo.contract04.sourceFile";

NSError *PXRContract04MakeError(NSString *code, NSString *message) {
    NSString *safeCode = code.length > 0 ? code : @"CONFIG_BINDING_UNRESOLVED";
    return [NSError errorWithDomain:PXRCoreErrorDomain
                               code:1
                           userInfo:@{
                               PXRCodeKey: safeCode,
                               NSLocalizedDescriptionKey: message.length > 0 ? message : safeCode,
                           }];
}

id PXRContract04DeepCopyJSON(id value) {
    if (value == nil || value == [NSNull null]) {
        return [NSNull null];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *copy = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)value) {
            copy[key] = PXRContract04DeepCopyJSON([(NSDictionary *)value objectForKey:key]);
        }
        return [copy copy];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *copy = [NSMutableArray array];
        for (id item in (NSArray *)value) {
            [copy addObject:PXRContract04DeepCopyJSON(item)];
        }
        return [copy copy];
    }
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
        return [value copy];
    }
    return value;
}

NSString *PXRContract04DeepJSONString(id value) {
    return PXRJSONText(value ?: [NSNull null], NULL);
}

@implementation PXRContract04Diagnostic
- (instancetype)initWithStage:(NSString *)stage code:(NSString *)code path:(NSString *)path {
    self = [super init];
    if (self != nil) {
        _stage = [stage ?: @"" copy];
        _code = [code ?: @"" copy];
        _path = [path ?: @"" copy];
    }
    return self;
}
@end

@implementation PXRContract04Options
+ (instancetype)options {
    return [[self alloc] init];
}
- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _hostAllowNoPolicy = NO;
        _maxStepsCeiling = 0;
        _openTimeoutMs = 5000;
        _cleanupTimeoutMs = 1000;
    }
    return self;
}
@end

@implementation PXRContract04ModelBinding
@end

@implementation PXRContract04ToolBinding
@end

@implementation PXRContract04PolicyBinding
@end

@implementation PXRContract04MCPBinding
- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _identifier = @"";
        _binding = @"";
        _capabilities = @[];
        _owned = NO;
    }
    return self;
}
@end

@implementation PXRContract04ExtensionPlan
- (instancetype)initWithIdentifier:(NSString *)identifier version:(NSString *)version digest:(NSString *)digest {
    self = [super init];
    if (self != nil) {
        _identifier = [identifier ?: @"" copy];
        _version = [version ?: @"" copy];
        _digest = [digest ?: @"" copy];
    }
    return self;
}
@end

@implementation PXRContract04Host
- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _capabilities = @[@"final-tool-reauthorization"];
        _extensionSupported = ^BOOL(NSString *identifier) {
            return identifier.length > 0;
        };
        _extensionPlan = ^PXRContract04ExtensionPlan *(NSString *identifier, NSDictionary *config) {
            (void)config;
            return [[PXRContract04ExtensionPlan alloc] initWithIdentifier:identifier
                                                                     version:@"1.0.0"
                                                                      digest:@"sha256:fixture"];
        };
        _extensionVerify = ^BOOL(PXRContract04ExtensionPlan *plan) {
            return plan.identifier.length > 0;
        };
        _extensionInstall = ^id(PXRContract04ExtensionPlan *plan) {
            (void)plan;
            return [[NSObject alloc] init];
        };
        _extensionActivate = ^BOOL(PXRContract04ExtensionPlan *plan, id installed) {
            return plan.identifier.length > 0 && installed != nil;
        };
        _extensionCleanup = ^BOOL(PXRContract04ExtensionPlan *plan, id installed) {
            (void)plan;
            (void)installed;
            return YES;
        };
    }
    return self;
}
@end

@implementation PXRContract04Report
- (instancetype)initWithRevision:(NSString *)revision
                       mcpServers:(NSArray<NSString *> *)mcpServers
                 skippedMcpServers:(NSArray<NSString *> *)skippedMcpServers
                      extensions:(NSArray<NSString *> *)extensions
                skippedExtensions:(NSArray<NSString *> *)skippedExtensions {
    self = [super init];
    if (self != nil) {
        _revision = [revision ?: @"" copy];
        _mcpServers = [mcpServers ?: @[] copy];
        _skippedMcpServers = [skippedMcpServers ?: @[] copy];
        _extensions = [extensions ?: @[] copy];
        _skippedExtensions = [skippedExtensions ?: @[] copy];
    }
    return self;
}
@end
