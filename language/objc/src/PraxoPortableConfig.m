#import "PraxoPortableConfig.h"

#import "PraxoJSON.h"

NSString *const PXRPortableConfigErrorDomain = @"PXRPortableConfig";

@interface PXRPortableConfig ()

@property (nonatomic, copy, readwrite) NSDictionary<NSString *, id> *root;
@property (nonatomic, copy, readwrite) NSString *localId;
@property (nonatomic, copy, readwrite) NSString *appName;
@property (nonatomic, copy, readwrite) NSString *appDescription;
@property (nonatomic, copy, readwrite) NSString *modelId;
@property (nonatomic, copy, readwrite) NSString *logLevel;
@property (nonatomic, copy, readwrite) NSString *profileMode;
@property (nonatomic, copy, readwrite) NSString *profileEffort;

@end

static NSError *PortableError(NSString *code, NSString *path) {
    return [NSError errorWithDomain:PXRPortableConfigErrorDomain
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: code,
                                      @"path": path}];
}

static BOOL SchemaFail(NSError **error, NSString *path) {
    if (error != NULL) {
        *error = PortableError(@"INVALID_SCHEMA", path);
    }
    return NO;
}

static BOOL SemanticsFail(NSError **error, NSString *path) {
    if (error != NULL) {
        *error = PortableError(@"INVALID_SEMANTICS", path);
    }
    return NO;
}

static NSString *Text(NSDictionary<NSString *, id> *object, NSString *key) {
    id value = object[key];
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static BOOL OnlyKeys(NSDictionary<NSString *, id> *object,
                     NSArray<NSString *> *allowed) {
    for (NSString *key in object) {
        if (![allowed containsObject:key]) {
            return NO;
        }
    }
    return YES;
}

static BOOL AsciiAlnum(unichar ch) {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z')
        || (ch >= 'A' && ch <= 'Z');
}

static BOOL AsciiDigit(unichar ch) {
    return ch >= '0' && ch <= '9';
}

static BOOL TokenText(NSString *text) {
    if (text.length == 0) {
        return NO;
    }
    NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    return ![space characterIsMember:[text characterAtIndex:0]]
        && ![space characterIsMember:[text characterAtIndex:text.length - 1]];
}

static BOOL IdentSegment(NSString *text, NSUInteger start, NSUInteger length) {
    if (length == 0) {
        return NO;
    }
    for (NSUInteger index = 0; index < length; index++) {
        unichar ch = [text characterAtIndex:start + index];
        if (!AsciiAlnum(ch) && ch != '_') {
            return NO;
        }
    }
    return YES;
}

static BOOL IdText(NSString *text) {
    NSUInteger length = text.length;
    NSInteger version = -1;
    for (NSUInteger index = 0; index + 2 < length; index++) {
        if ([text characterAtIndex:index] == '.'
            && [text characterAtIndex:index + 1] == 'v'
            && AsciiDigit([text characterAtIndex:index + 2])) {
            version = (NSInteger)index;
        }
    }
    if (version <= 0) {
        return NO;
    }
    NSRange dot = [text rangeOfString:@"."];
    if (dot.location == NSNotFound || dot.location >= (NSUInteger)version) {
        return NO;
    }
    for (NSUInteger index = (NSUInteger)version + 2; index < length; index++) {
        if (!AsciiDigit([text characterAtIndex:index])) {
            return NO;
        }
    }
    NSUInteger start = 0;
    for (NSUInteger index = 0; index <= (NSUInteger)version; index++) {
        if (index == (NSUInteger)version
            || [text characterAtIndex:index] == '.') {
            if (!IdentSegment(text, start, index - start)) {
                return NO;
            }
            start = index + 1;
        }
    }
    return YES;
}

static BOOL ModelText(NSString *text) {
    if (text.length == 0 || !AsciiAlnum([text characterAtIndex:0])) {
        return NO;
    }
    for (NSUInteger index = 1; index < text.length; index++) {
        unichar ch = [text characterAtIndex:index];
        if (!AsciiAlnum(ch) && ch != '.' && ch != '_' && ch != ':'
            && ch != '/' && ch != '-') {
            return NO;
        }
    }
    return YES;
}

static BOOL ToolText(NSString *text) {
    if (text.length == 0) {
        return NO;
    }
    for (NSUInteger index = 0; index < text.length; index++) {
        unichar ch = [text characterAtIndex:index];
        if (!AsciiAlnum(ch) && ch != '_' && ch != '.' && ch != ':'
            && ch != '-') {
            return NO;
        }
    }
    return YES;
}

static BOOL EnumText(NSString *text, NSArray<NSString *> *values) {
    return [values containsObject:text];
}

static BOOL SchemaApp(NSDictionary<NSString *, id> *root, NSError **error) {
    id app = root[@"app"];
    if (![app isKindOfClass:[NSDictionary class]]
        || !OnlyKeys(app, @[@"name", @"description"])) {
        return SchemaFail(error, @"app");
    }
    if (!TokenText(Text(app, @"name"))) {
        return SchemaFail(error, @"app.name");
    }
    id description = app[@"description"];
    if (description != nil && ![description isKindOfClass:[NSString class]]) {
        return SchemaFail(error, @"app.description");
    }
    return YES;
}

static BOOL SchemaModel(NSDictionary<NSString *, id> *root, NSError **error) {
    id model = root[@"model"];
    if (![model isKindOfClass:[NSDictionary class]]
        || !OnlyKeys(model, @[@"id", @"params"])) {
        return SchemaFail(error, @"model");
    }
    if (!ModelText(Text(model, @"id"))) {
        return SchemaFail(error, @"model.id");
    }
    id params = model[@"params"];
    if (params != nil) {
        if (![params isKindOfClass:[NSDictionary class]]) {
            return SchemaFail(error, @"model.params");
        }
        for (id value in [params allValues]) {
            if (!PXRIsNumberValue(value) && !PXRIsBooleanValue(value)
                && ![value isKindOfClass:[NSString class]]) {
                return SchemaFail(error, @"model.params");
            }
        }
    }
    return YES;
}

static BOOL SchemaTools(NSDictionary<NSString *, id> *root, NSError **error) {
    id tools = root[@"tools"];
    if (tools == nil) {
        return YES;
    }
    if (![tools isKindOfClass:[NSArray class]]) {
        return SchemaFail(error, @"tools");
    }
    for (id item in tools) {
        if (![item isKindOfClass:[NSDictionary class]]
            || !OnlyKeys(item, @[@"name", @"description", @"inputSchema",
                                @"approval"])) {
            return SchemaFail(error, @"tools");
        }
        if (!ToolText(Text(item, @"name"))) {
            return SchemaFail(error, @"tools[].name");
        }
        id description = item[@"description"];
        if (description != nil
            && ![description isKindOfClass:[NSString class]]) {
            return SchemaFail(error, @"tools[].description");
        }
        id schema = item[@"inputSchema"];
        if (schema != nil
            && ![schema isKindOfClass:[NSDictionary class]]
            && ![schema isKindOfClass:[NSArray class]]
            && !PXRIsBooleanValue(schema)) {
            return SchemaFail(error, @"tools[].inputSchema");
        }
        id approval = item[@"approval"];
        if (approval != nil
            && ![approval isKindOfClass:[NSDictionary class]]) {
            return SchemaFail(error, @"tools[].approval");
        }
    }
    return YES;
}

static BOOL SchemaMcp(NSDictionary<NSString *, id> *root, NSError **error) {
    id servers = root[@"mcp_servers"];
    if (servers == nil) {
        return YES;
    }
    if (![servers isKindOfClass:[NSDictionary class]]) {
        return SchemaFail(error, @"mcp_servers");
    }
    for (NSString *key in servers) {
        id entry = servers[key];
        if (![entry isKindOfClass:[NSDictionary class]]
            || !OnlyKeys(entry, @[@"ref", @"transport"])) {
            return SchemaFail(error, @"mcp_servers");
        }
        if (!TokenText(Text(entry, @"ref"))) {
            return SchemaFail(error, @"mcp_servers[].ref");
        }
        id transport = entry[@"transport"];
        if (transport != nil
            && (![transport isKindOfClass:[NSString class]]
                || !EnumText(transport, @[@"stdio", @"http", @"sse"]))) {
            return SchemaFail(error, @"mcp_servers[].transport");
        }
    }
    return YES;
}

static BOOL SchemaPolicy(NSDictionary<NSString *, id> *root, NSError **error) {
    id policy = root[@"policy"];
    if (policy == nil) {
        return YES;
    }
    if (![policy isKindOfClass:[NSDictionary class]]
        || !OnlyKeys(policy, @[@"file"])) {
        return SchemaFail(error, @"policy");
    }
    id file = policy[@"file"];
    if (file != nil && ![file isKindOfClass:[NSString class]]) {
        return SchemaFail(error, @"policy.file");
    }
    return YES;
}

static BOOL SchemaObservability(NSDictionary<NSString *, id> *root,
                                NSError **error) {
    id observability = root[@"observability"];
    if (observability == nil) {
        return YES;
    }
    if (![observability isKindOfClass:[NSDictionary class]]
        || !OnlyKeys(observability, @[@"log_level"])) {
        return SchemaFail(error, @"observability");
    }
    id level = observability[@"log_level"];
    if (level != nil
        && (![level isKindOfClass:[NSString class]]
            || !EnumText(level, @[@"debug", @"info", @"warn", @"error"]))) {
        return SchemaFail(error, @"observability.log_level");
    }
    return YES;
}

static BOOL SchemaProfile(NSDictionary<NSString *, id> *root, NSError **error) {
    id profile = root[@"profile"];
    if (profile == nil) {
        return YES;
    }
    if (![profile isKindOfClass:[NSDictionary class]]
        || !OnlyKeys(profile, @[@"mode", @"effort"])) {
        return SchemaFail(error, @"profile");
    }
    id mode = profile[@"mode"];
    if (mode != nil
        && (![mode isKindOfClass:[NSString class]]
            || !EnumText(mode, @[@"neutral", @"react", @"reflexion"]))) {
        return SchemaFail(error, @"profile.mode");
    }
    id effort = profile[@"effort"];
    if (effort != nil
        && (![effort isKindOfClass:[NSString class]]
            || !EnumText(effort, @[@"low", @"medium", @"high"]))) {
        return SchemaFail(error, @"profile.effort");
    }
    return YES;
}

static BOOL SchemaExtensions(NSDictionary<NSString *, id> *root,
                             NSError **error) {
    id extensions = root[@"extensions"];
    if (extensions == nil) {
        return YES;
    }
    if (![extensions isKindOfClass:[NSArray class]]) {
        return SchemaFail(error, @"extensions");
    }
    for (id item in extensions) {
        if (![item isKindOfClass:[NSDictionary class]]
            || !OnlyKeys(item, @[@"id", @"required", @"config"])) {
            return SchemaFail(error, @"extensions");
        }
        if (!IdText(Text(item, @"id"))) {
            return SchemaFail(error, @"extensions[].id");
        }
        id required = item[@"required"];
        if (required != nil && !PXRIsBooleanValue(required)) {
            return SchemaFail(error, @"extensions[].required");
        }
    }
    return YES;
}

static BOOL SchemaRoot(id value, NSError **error) {
    if (![value isKindOfClass:[NSDictionary class]]) {
        return SchemaFail(error, @"config");
    }
    NSDictionary<NSString *, id> *root = value;
    if (!OnlyKeys(root, @[@"localId", @"core_config_version", @"app",
                          @"model", @"tools", @"policy", @"mcp_servers",
                          @"observability", @"extensions", @"profile"])) {
        return SchemaFail(error, @"config");
    }
    if (!TokenText(Text(root, @"localId"))) {
        return SchemaFail(error, @"localId");
    }
    if (![Text(root, @"core_config_version") isEqualToString:@"1.0"]) {
        return SchemaFail(error, @"core_config_version");
    }
    return SchemaApp(root, error) && SchemaModel(root, error)
        && SchemaTools(root, error) && SchemaMcp(root, error)
        && SchemaPolicy(root, error) && SchemaObservability(root, error)
        && SchemaProfile(root, error) && SchemaExtensions(root, error);
}

static BOOL SemanticsTools(NSDictionary<NSString *, id> *root,
                           NSError **error) {
    NSArray *tools = root[@"tools"];
    if (![tools isKindOfClass:[NSArray class]]) {
        return YES;
    }
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (NSDictionary<NSString *, id> *tool in tools) {
        NSString *name = Text(tool, @"name");
        if ([names containsObject:name]) {
            return SchemaFail(error, @"tools[].name");
        }
        [names addObject:name];
    }
    return YES;
}

static BOOL SemanticsIdentity(NSDictionary<NSString *, id> *root,
                              NSError **error) {
    if ([Text(root[@"app"], @"name") isEqualToString:Text(root, @"localId")]) {
        return SemanticsFail(error, @"app.name");
    }
    return YES;
}

static BOOL SemanticsExtensions(NSDictionary<NSString *, id> *root,
                                PXRExtensionKnown known, NSError **error) {
    NSArray *extensions = root[@"extensions"];
    if (![extensions isKindOfClass:[NSArray class]]) {
        return YES;
    }
    NSMutableSet<NSString *> *identifiers = [NSMutableSet set];
    for (NSDictionary<NSString *, id> *extension in extensions) {
        NSString *identifier = Text(extension, @"id");
        if ([identifiers containsObject:identifier]) {
            return SemanticsFail(error, @"extensions[].id");
        }
        [identifiers addObject:identifier];
        BOOL required = extension[@"required"] == nil
            || [extension[@"required"] boolValue];
        if (required && (known == nil || !known(identifier))) {
            return SemanticsFail(error, @"extensions[].id");
        }
    }
    return YES;
}

static BOOL ValidateValue(id value, PXRExtensionKnown known, NSError **error) {
    if (!SchemaRoot(value, error)) {
        return NO;
    }
    NSDictionary<NSString *, id> *root = value;
    return SemanticsTools(root, error) && SemanticsIdentity(root, error)
        && SemanticsExtensions(root, known, error);
}

BOOL PXRPortableConfigValidate(NSString *text, PXRExtensionKnown known,
                               NSError **error) {
    id value = nil;
    NSError *parseError = nil;
    if (!PXRParseJSONText(text, &value, &parseError)) {
        if (error != NULL) {
            *error = PortableError(@"INVALID_JSON", @"config");
        }
        return NO;
    }
    return ValidateValue(value, known, error);
}

PXRPortableConfig *PXRPortableConfigLoad(NSString *text, PXRExtensionKnown known,
                                         NSError **error) {
    if (!PXRPortableConfigValidate(text, known, error)) {
        return nil;
    }
    id value = nil;
    if (!PXRParseJSONText(text, &value, NULL)
        || ![value isKindOfClass:[NSDictionary class]]) {
        if (error != NULL) {
            *error = PortableError(@"INVALID_JSON", @"config");
        }
        return nil;
    }
    PXRPortableConfig *config = [[PXRPortableConfig alloc] init];
    config.root = value;
    config.localId = Text(value, @"localId");
    config.appName = Text(value[@"app"], @"name");
    config.appDescription = Text(value[@"app"], @"description");
    config.modelId = Text(value[@"model"], @"id");
    config.logLevel = Text(value[@"observability"], @"log_level");
    config.profileMode = Text(value[@"profile"], @"mode");
    config.profileEffort = Text(value[@"profile"], @"effort");
    return config;
}

@implementation PXRPortableConfig

- (BOOL)allowsTool:(NSString *)name {
    NSArray *tools = self.root[@"tools"];
    if (![tools isKindOfClass:[NSArray class]]) {
        return NO;
    }
    for (NSDictionary<NSString *, id> *tool in tools) {
        if ([Text(tool, @"name") isEqualToString:name]) {
            return YES;
        }
    }
    return NO;
}

@end
