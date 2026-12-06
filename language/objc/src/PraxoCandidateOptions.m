#import "PraxoCandidate.h"

NSString *const PXRCandidateVersion = @"0.11.0";
NSString *const PXRCandidateTargetSpecVersion = @"0.3.0";

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

@implementation PXRCandidateOptions

+ (instancetype)optionsWithModel:(PXRModelGenerate)model {
    return [self optionsWithLegacyOptions:PXRAgentOptionsCreate(model)];
}

+ (instancetype)optionsWithLegacyOptions:(NSMutableDictionary<NSString *, id> *)legacyOptions {
    PXRCandidateOptions *options = [[self alloc] init];
    options.legacyOptions = legacyOptions ?: [NSMutableDictionary dictionary];
    return options;
}

- (void)allRegisteredTools {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSDictionary *tool in PXRArray(self.legacyOptions[@"tools"])) {
        [names addObject:PXRString(tool[@"name"])];
    }
    self.toolScope = names;
}

@end
