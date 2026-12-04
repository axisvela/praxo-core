#import <Foundation/Foundation.h>

#import "PraxoJSON.h"
#import "PraxoKelivela.h"

static NSDictionary<NSString *, id> *PXRKelivelaDecode(NSString *body) {
    id value = nil;
    NSError *error = nil;
    if (!PXRParseJSONText(body ?: @"", &value, &error) ||
        ![value isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    return value;
}

static NSDictionary<NSString *, id> *PXRKelivelaFindTool(
    NSArray<NSDictionary<NSString *, id> *> *tools,
    NSString *name) {
    for (NSDictionary *tool in tools) {
        if ([tool[@"name"] isEqualToString:name]) return tool;
    }
    return nil;
}

void runKelivelaTests(void (*check)(BOOL, NSString *)) {
    __block NSMutableArray<NSDictionary<NSString *, id> *> *requests =
        [NSMutableArray array];
    __block NSString *stored = @"";
    __block BOOL closed = NO;
    PXRKelivelaTransport transport = ^NSDictionary<NSString *, id> *(
        NSString *method, NSString *url, NSDictionary<NSString *, id> *headers,
        NSData *body, NSError **error) {
        (void)error;
        NSString *text = body == nil ? @"" :
            ([[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding] ?: @"");
        [requests addObject:@{@"method": method ?: @"",
                              @"url": url ?: @"",
                              @"headers": headers ?: @{},
                              @"body": text}];
        NSString *path = url ?: @"";
        NSRange query = [path rangeOfString:@"?"];
        if (query.location != NSNotFound) {
            path = [path substringToIndex:query.location];
        }
        if ([method isEqualToString:@"POST"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes"]) {
            return @{@"status": @201,
                     @"body": @"{\"id\":\"sbx-1\",\"state\":\"creating\"}"};
        }
        if ([method isEqualToString:@"GET"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1"]) {
            return @{@"status": @200, @"body": closed
                ? @"{\"id\":\"sbx-1\",\"state\":\"closed\"}"
                : @"{\"id\":\"sbx-1\",\"state\":\"ready\"}"};
        }
        if ([method isEqualToString:@"POST"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-3/attach"]) {
            return @{@"status": @200,
                     @"body": @"{\"id\":\"sbx-3\",\"state\":\"ready\"}"};
        }
        if ([method isEqualToString:@"PUT"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files"]) {
            NSDictionary *payload = PXRKelivelaDecode(text);
            stored = payload[@"contentBase64"] ?: @"";
            return @{@"status": @200,
                     @"body": @"{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"version\":\"1\"}"};
        }
        if ([method isEqualToString:@"GET"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files"]) {
            return @{@"status": @200,
                     @"body": [NSString stringWithFormat:
                        @"{\"path\":\"notes.txt\",\"contentBase64\":\"%@\"}", stored]};
        }
        if ([method isEqualToString:@"DELETE"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files"]) {
            stored = @"";
            return @{@"status": @204, @"body": @""};
        }
        if ([method isEqualToString:@"GET"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/entries"]) {
            return @{@"status": @200,
                     @"body": @"{\"entries\":[{\"path\":\"notes.txt\",\"name\":\"notes.txt\"}]}"};
        }
        if ([method isEqualToString:@"POST"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/operations"]) {
            return @{@"status": @201,
                     @"body": @"{\"id\":\"op-1\",\"state\":\"queued\"}"};
        }
        if ([method isEqualToString:@"GET"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/operations/op-1"]) {
            return @{@"status": @200,
                     @"body": @"{\"id\":\"op-1\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"ok\",\"stderr\":\"\"}"};
        }
        if ([method isEqualToString:@"POST"] &&
            [path isEqualToString:@"https://kelivela.test/sandbox/v1/sandboxes/sbx-1/close"]) {
            closed = YES;
            return @{@"status": @200,
                     @"body": @"{\"id\":\"sbx-1\",\"state\":\"closing\"}"};
        }
        return @{@"status": @404, @"body": @"{\"error\":{\"code\":\"NOT_FOUND\"}}"};
    };

    NSMutableDictionary *config = PXRKelivelaConfigCreate(
        @"https://kelivela.test", @"token", @"reference", @"1");
    config[@"transport"] = [transport copy];
    NSError *error = nil;
    NSDictionary *session = PXRKelivelaOpen(config, @"create-1", &error);
    check(session != nil && error == nil, @"kelivela open");
    check([session[@"id"] isEqualToString:@"sbx-1"], @"kelivela id");

    NSDictionary *create = requests.firstObject;
    check([create[@"method"] isEqualToString:@"POST"], @"kelivela create method");
    check([create[@"url"] isEqualToString:
        @"https://kelivela.test/sandbox/v1/sandboxes"], @"kelivela create url");
    check([create[@"headers"][@"Idempotency-Key"] isEqualToString:@"create-1"],
          @"kelivela create key");
    check([create[@"headers"][@"Authorization"] isEqualToString:@"Bearer token"],
          @"kelivela authorization");
    NSDictionary *created = PXRKelivelaDecode(create[@"body"]);
    check([created[@"templateId"] isEqualToString:@"reference"],
          @"kelivela template");
    check([created[@"capabilities"] count] == 3, @"kelivela capabilities");
    check([created[@"requirements"][@"network"] isEqualToString:@"deny"],
          @"kelivela network");

    NSArray<NSDictionary<NSString *, id> *> *tools = PXRKelivelaTools(session);
    check(tools.count == 5, @"kelivela tool count");
    NSError *toolError = nil;
    NSDictionary *writeTool = PXRKelivelaFindTool(tools, @"fs.write");
    PXRToolInvoke invoke = writeTool[@"invoke"];
    id written = invoke(@{@"path": @"notes.txt", @"content": @"hello"},
                        &toolError);
    check([written[@"version"] isEqualToString:@"1"], @"kelivela write");
    NSDictionary *readTool = PXRKelivelaFindTool(tools, @"fs.read");
    invoke = readTool[@"invoke"];
    id read = invoke(@{@"path": @"notes.txt"}, &toolError);
    check([read[@"content"] isEqualToString:@"hello"], @"kelivela read");
    NSDictionary *listTool = PXRKelivelaFindTool(tools, @"fs.list");
    invoke = listTool[@"invoke"];
    id listed = invoke(@{}, &toolError);
    check([listed[@"entries"] count] == 1, @"kelivela list");
    NSDictionary *executeTool = PXRKelivelaFindTool(tools, @"fs.execute");
    invoke = executeTool[@"invoke"];
    id executed = invoke(@{@"command": @[@"echo", @"ok"]}, &toolError);
    check([executed[@"stdout"] isEqualToString:@"ok"], @"kelivela execute");
    NSDictionary *deleteTool = PXRKelivelaFindTool(tools, @"fs.delete");
    invoke = deleteTool[@"invoke"];
    id deleted = invoke(@{@"path": @"notes.txt"}, &toolError);
    check([deleted[@"status"] isEqualToString:@"deleted"], @"kelivela delete");
    check(stored.length == 0, @"kelivela delete effect");

    NSDictionary *sandbox = PXRKelivelaClose(session, &error);
    check(sandbox != nil && [sandbox[@"state"] isEqualToString:@"closed"],
          @"kelivela close");

    NSDictionary *attached = PXRKelivelaAttach(config, @"sbx-3", &error);
    check(attached != nil && [attached[@"id"] isEqualToString:@"sbx-3"],
          @"kelivela attach");

    NSMutableDictionary *denied = PXRKelivelaConfigCreate(
        @"https://kelivela.test", @"token", @"reference", @"1");
    denied[@"transport"] = [^NSDictionary<NSString *, id> *(
        NSString *method, NSString *url, NSDictionary<NSString *, id> *headers,
        NSData *body, NSError **transportError) {
        (void)method;
        (void)url;
        (void)headers;
        (void)body;
        (void)transportError;
        return @{@"status": @403,
                 @"body": @"{\"error\":{\"code\":\"PERMISSION_DENIED\",\"message\":\"denied\"}}"};
    } copy];
    error = nil;
    check(PXRKelivelaOpen(denied, @"key", &error) == nil &&
          [PXRCodeFromError(error) isEqualToString:@"KELIVELA_PERMISSION_DENIED"],
          @"kelivela denied error");

    NSMutableDictionary *invalid = PXRKelivelaConfigCreate(
        @"http://example.com", @"token", @"reference", @"1");
    invalid[@"transport"] = [^NSDictionary<NSString *, id> *(
        NSString *method, NSString *url, NSDictionary<NSString *, id> *headers,
        NSData *body, NSError **transportError) {
        (void)method;
        (void)url;
        (void)headers;
        (void)body;
        (void)transportError;
        return @{@"status": @200, @"body": @"{}"};
    } copy];
    error = nil;
    check(PXRKelivelaOpen(invalid, @"key", &error) == nil &&
          [PXRCodeFromError(error) isEqualToString:@"KELIVELA_INVALID_CONFIG"],
          @"kelivela invalid config");

    closed = NO;
    NSMutableDictionary *detach = PXRKelivelaConfigCreate(
        @"https://kelivela.test", @"token", @"reference", @"1");
    detach[@"cleanup"] = @"detach";
    detach[@"transport"] = [transport copy];
    NSDictionary *detachSession = PXRKelivelaOpen(detach, @"create-2", &error);
    check(detachSession != nil, @"kelivela detach open");
    NSUInteger before = requests.count;
    PXRKelivelaClose(detachSession, &error);
    check(requests.count == before, @"kelivela detach does not close");
}

static NSUInteger example_failures;
static void example_check(BOOL condition, NSString *message) {
    if (!condition) {
        example_failures++;
        fprintf(stderr, "FAIL %s\n", message.UTF8String);
    }
}

int main(void) {
    @autoreleasepool {
        runKelivelaTests(example_check);
        if (example_failures != 0) return 1;
        printf("kelivela example: ok\n");
    }
    return 0;
}
