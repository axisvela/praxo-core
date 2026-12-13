#import "PraxoPortableShared.h"

#import <math.h>

BOOL PXRPSSchemaDocument(
    NSDictionary *root, NSMutableArray<PXRPortableSharedDiagnostic *> *out);
void PXRPSSemanticsDocument(
    NSDictionary *root,
    BOOL hostAllowNoPolicy,
    NSMutableArray<PXRPortableSharedDiagnostic *> *out);

NSString *const PXRPortableSharedApiVersion = @"praxo.config/v1";
NSString *const PXRPortableSharedContractVersion = @"0.3.0";
NSString *const PXRPortableSharedEmptyScopeSentinel = @"\x01praxo.portable.empty-scope";
NSUInteger const PXRPortableSharedMaxInputBytes = 1048576;
NSInteger const PXRPortableSharedMaxDepth = 64;
NSInteger const PXRPortableSharedDefaultMaxSteps = 8;

@implementation PXRPortableSharedModelHints
@end

@implementation PXRPortableSharedExtensionPlan

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _identifier = @"";
        _version = @"";
        _digest = @"";
        _permissions = @[];
    }
    return self;
}

@end

@implementation PXRPortableSharedBindings

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _capabilities = @[];
    }
    return self;
}

@end

@implementation PXRPortableSharedOptions
@end

@implementation PXRPortableSharedDiagnostic

+ (instancetype)diagnosticWithStage:(NSString *)stage
                               code:(NSString *)code
                               path:(NSString *)path {
    PXRPortableSharedDiagnostic *diagnostic = [[self alloc] init];
    diagnostic->_stage = [stage copy];
    diagnostic->_code = [code copy];
    diagnostic->_path = [path copy];
    return diagnostic;
}

@end

@implementation PXRPortableSharedResult

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _extensions = @[];
        _skippedExtensions = @[];
        _diagnostics = @[];
    }
    return self;
}

- (BOOL)isOk {
    return self.options != nil;
}

@end

BOOL PXRPSIsDictionary(id value) {
    return [value isKindOfClass:[NSDictionary class]];
}

BOOL PXRPSIsArray(id value) {
    return [value isKindOfClass:[NSArray class]];
}

BOOL PXRPSNonEmptyString(id value) {
    return [value isKindOfClass:[NSString class]]
        && [(NSString *)value length] > 0;
}

BOOL PXRPSReadInteger(id value, long long *result) {
    if (!PXRIsNumberValue(value)) {
        return NO;
    }
    double number = [(NSNumber *)value doubleValue];
    if (!isfinite(number) || trunc(number) != number) {
        return NO;
    }
    if (number < -9223372036854775808.0 || number > 9223372036854775807.0) {
        return NO;
    }
    if (result != NULL) {
        *result = (long long)number;
    }
    return YES;
}

BOOL PXRPSOnlyKeys(NSDictionary *object, NSArray<NSString *> *keys) {
    NSSet *allowed = [NSSet setWithArray:keys];
    for (id key in object) {
        if (![allowed containsObject:key]) {
            return NO;
        }
    }
    return YES;
}

static BOOL PXRPSIsSpace(unichar c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static BOOL PXRPSUTF8Valid(const uint8_t *bytes, NSUInteger length) {
    NSUInteger index = 0;
    while (index < length) {
        uint8_t first = bytes[index];
        if (first < 0x80) {
            index++;
            continue;
        }
        NSUInteger extra;
        unsigned int code;
        if ((first & 0xE0) == 0xC0) {
            extra = 1;
            code = first & 0x1F;
        } else if ((first & 0xF0) == 0xE0) {
            extra = 2;
            code = first & 0x0F;
        } else if ((first & 0xF8) == 0xF0) {
            extra = 3;
            code = first & 0x07;
        } else {
            return NO;
        }
        index++;
        for (NSUInteger step = 0; step < extra; step++) {
            if (index >= length || (bytes[index] & 0xC0) != 0x80) {
                return NO;
            }
            code = (code << 6) | (bytes[index] & 0x3F);
            index++;
        }
        if (extra == 1 && code < 0x80) return NO;
        if (extra == 2 && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF))) {
            return NO;
        }
        if (extra == 3 && (code < 0x10000 || code > 0x10FFFF)) return NO;
    }
    return YES;
}

static BOOL PXRPSStringEnd(NSString *text, NSUInteger start, NSUInteger *end) {
    NSUInteger index = start + 1;
    while (index < text.length) {
        unichar c = [text characterAtIndex:index];
        if (c == '\\') {
            index += 2;
        } else if (c == '"') {
            *end = index + 1;
            return YES;
        } else {
            index++;
        }
    }
    return NO;
}

static BOOL PXRPSValueEnd(NSString *text, NSUInteger start, NSUInteger *end) {
    NSUInteger index = start;
    while (index < text.length && PXRPSIsSpace([text characterAtIndex:index])) {
        index++;
    }
    if (index >= text.length) {
        return NO;
    }
    unichar c = [text characterAtIndex:index];
    if (c == '"') {
        return PXRPSStringEnd(text, index, end);
    }
    if (c == '{' || c == '[') {
        NSUInteger depth = 0;
        while (index < text.length) {
            unichar ch = [text characterAtIndex:index];
            if (ch == '"') {
                NSUInteger next = index;
                if (!PXRPSStringEnd(text, index, &next)) {
                    return NO;
                }
                index = next;
                continue;
            }
            if (ch == '{' || ch == '[') {
                depth++;
            } else if (ch == '}' || ch == ']') {
                if (depth > 0) depth--;
                if (depth == 0) {
                    *end = index + 1;
                    return YES;
                }
            }
            index++;
        }
        return NO;
    }
    NSUInteger begin = index;
    while (index < text.length) {
        unichar ch = [text characterAtIndex:index];
        if (PXRPSIsSpace(ch) || ch == ',' || ch == ']' || ch == '}') {
            break;
        }
        index++;
    }
    *end = index;
    return index > begin;
}

static NSString *PXRPSPreScanCode(NSString *text) {
    NSUInteger end = 0;
    if (PXRPSValueEnd(text, 0, &end)) {
        NSUInteger rest = end;
        while (rest < text.length && PXRPSIsSpace([text characterAtIndex:rest])) {
            rest++;
        }
        if (rest < text.length) {
            return @"CONFIG_JSON_TRAILING";
        }
    }
    NSMutableArray<NSMutableSet<NSString *> *> *keys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    NSUInteger index = 0;
    while (index < text.length) {
        unichar ch = [text characterAtIndex:index];
        if (ch == '"') {
            NSUInteger next = index;
            if (!PXRPSStringEnd(text, index, &next)) {
                return @"CONFIG_JSON_INVALID";
            }
            if (keys.count > 0 && [kinds.lastObject charValue] == '{') {
                NSUInteger after = next;
                while (after < text.length
                       && PXRPSIsSpace([text characterAtIndex:after])) {
                    after++;
                }
                if (after < text.length
                    && [text characterAtIndex:after] == ':') {
                    NSString *key = [text substringWithRange:
                        NSMakeRange(index + 1, next - index - 2)];
                    if ([keys.lastObject containsObject:key]) {
                        return @"CONFIG_JSON_DUPLICATE_KEY";
                    }
                    [keys.lastObject addObject:key];
                }
            }
            index = next;
            continue;
        }
        if (ch == '{' || ch == '[') {
            [keys addObject:[NSMutableSet set]];
            [kinds addObject:@(ch)];
            if (keys.count > (NSUInteger)PXRPortableSharedMaxDepth) {
                return @"CONFIG_INPUT_TOO_DEEP";
            }
        } else if ((ch == '}' || ch == ']') && keys.count > 0) {
            [keys removeLastObject];
            [kinds removeLastObject];
        }
        index++;
    }
    return nil;
}

static void PXRPSParseFail(NSMutableArray<PXRPortableSharedDiagnostic *> *out,
                           NSString *code) {
    [out addObject:[PXRPortableSharedDiagnostic diagnosticWithStage:@"parse"
                                                                code:code
                                                                path:@"config"]];
}

NSArray<PXRPortableSharedDiagnostic *> *PXRPSParseData(
    NSData *data, id _Nullable * _Nullable root) {
    NSMutableArray<PXRPortableSharedDiagnostic *> *out =
        [NSMutableArray array];
    if (data.length > PXRPortableSharedMaxInputBytes) {
        PXRPSParseFail(out, @"CONFIG_INPUT_TOO_LARGE");
        return out;
    }
    if (!PXRPSUTF8Valid(data.bytes, data.length)) {
        PXRPSParseFail(out, @"CONFIG_JSON_INVALID_UTF8");
        return out;
    }
    NSString *text = [[NSString alloc] initWithData:data
                                           encoding:NSUTF8StringEncoding];
    if (text == nil) {
        PXRPSParseFail(out, @"CONFIG_JSON_INVALID_UTF8");
        return out;
    }
    NSString *preScan = PXRPSPreScanCode(text);
    if (preScan != nil) {
        PXRPSParseFail(out, preScan);
        return out;
    }
    id parsed = nil;
    NSError *error = nil;
    if (!PXRParseJSONText(text, &parsed, &error)) {
        PXRPSParseFail(out, @"CONFIG_JSON_INVALID");
        return out;
    }
    if (!PXRPSIsDictionary(parsed)) {
        PXRPSParseFail(out, @"CONFIG_JSON_NOT_OBJECT");
        return out;
    }
    if (root != NULL) {
        *root = parsed;
    }
    return out;
}

NSArray<PXRPortableSharedDiagnostic *> *PXRPortableSharedValidateText(
    NSString *text, BOOL hostAllowNoPolicy) {
    NSData *data = [(text ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return @[[PXRPortableSharedDiagnostic
            diagnosticWithStage:@"parse"
                           code:@"CONFIG_JSON_INVALID_UTF8"
                           path:@"config"]];
    }
    return PXRPortableSharedValidateData(data, hostAllowNoPolicy);
}

NSArray<PXRPortableSharedDiagnostic *> *PXRPortableSharedValidateData(
    NSData *data, BOOL hostAllowNoPolicy) {
    id root = nil;
    NSArray<PXRPortableSharedDiagnostic *> *parse =
        PXRPSParseData(data ?: [NSData data], &root);
    if (parse.count > 0) {
        return parse;
    }
    NSMutableArray<PXRPortableSharedDiagnostic *> *out =
        [NSMutableArray array];
    if (!PXRPSSchemaDocument(root, out)) {
        return out;
    }
    PXRPSSemanticsDocument(root, hostAllowNoPolicy, out);
    return out;
}
