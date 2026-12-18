#import <Foundation/Foundation.h>

#import "PraxoCore.h"
#import "PraxoMCP.h"
#import "http_fixture.h"

@interface FakeMcpTransport : NSObject <PXRMcpTransport>
@property (nonatomic) BOOL closed;
@property (nonatomic, copy) NSString *notified;
@end

@implementation FakeMcpTransport

- (NSDictionary<NSString *, id> *)requestMethod:(NSString *)method
                                         params:(NSDictionary<NSString *, id> *)params
                                        timeout:(NSTimeInterval)timeout
                                          error:(NSError **)error {
    (void)params;
    (void)timeout;
    (void)error;
    if ([method isEqual:@"initialize"]) {
        return @{
            @"protocolVersion": @"2025-03-26",
            @"serverInfo": @{@"name": @"fake-http"},
        };
    }
    if ([method isEqual:@"tools/list"]) {
        return @{
            @"tools": @[
                @{
                    @"name": @"echo",
                    @"description": @"Echo input",
                    @"inputSchema": @{@"type": @"object"},
                },
            ],
        };
    }
    if ([method isEqual:@"tools/call"]) {
        return @{
            @"content": @[@{@"type": @"text", @"text": @"http-ok"}],
        };
    }
    return @{};
}

- (BOOL)notifyMethod:(NSString *)method
              params:(NSDictionary<NSString *, id> *)params
               error:(NSError **)error {
    (void)params;
    (void)error;
    self.notified = method;
    return YES;
}

- (void)close {
    self.closed = YES;
}

@end

static NSString *PXRTestPython(void) {
    const char *configured = getenv("PRAXO_PYTHON");
    if (configured != NULL && configured[0] != '\0') {
        return [NSString stringWithUTF8String:configured];
    }
#ifdef _WIN32
    const char *rawPath = getenv("PATH");
    if (rawPath != NULL) {
        NSString *path = [NSString stringWithUTF8String:rawPath];
        for (NSString *directory in [path componentsSeparatedByString:@";"]) {
            if (directory.length == 0) continue;
            NSString *candidate = [directory stringByAppendingPathComponent:
                @"python.exe"];
            if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate]) {
                return candidate;
            }
        }
    }
    return @"python";
#else
    const char *rawPath = getenv("PATH");
    if (rawPath != NULL) {
        NSString *path = [NSString stringWithUTF8String:rawPath];
        for (NSString *directory in [path componentsSeparatedByString:@":"]) {
            if (directory.length == 0) continue;
            for (NSString *name in @[@"python3", @"python"]) {
                NSString *candidate = [directory stringByAppendingPathComponent:name];
                if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate]) {
                    return candidate;
                }
            }
        }
    }
    return @"python3";
#endif
}

static NSString *PXRTestFixture(NSString *relative) {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *current = [[manager currentDirectoryPath]
        stringByAppendingPathComponent:relative];
    if ([manager fileExistsAtPath:current]) return current;
    NSString *nested = [[manager currentDirectoryPath]
        stringByAppendingPathComponent:@"language/objc"];
    nested = [nested stringByAppendingPathComponent:relative];
    return [manager fileExistsAtPath:nested] ? nested : current;
}

static NSString *PXRTestHugeBlob(void) {
    NSMutableString *huge = [NSMutableString stringWithCapacity:600000];
    for (int index = 0; index < 6000; index++) {
        [huge appendString:@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
                            @"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"];
    }
    return huge;
}

static void PXRTestStdioMcp(void (*check)(BOOL, NSString *)) {
    NSString *python = PXRTestPython();
    NSString *fixture = PXRTestFixture(@"tests/fixtures/mcp_stdio_fixture.py");
    NSError *error = nil;
    NSTimeInterval started = 0;
    NSDictionary *response = nil;

    PXRStdioMcpTransport *stdio = [[PXRStdioMcpTransport alloc]
        initWithCommand:python args:@[fixture, @"high-log"]];
    error = nil;
    started = [NSDate timeIntervalSinceReferenceDate];
    response = [stdio requestMethod:@"initialize"
                             params:@{}
                            timeout:5.0
                              error:&error];
    NSTimeInterval elapsed =
        [NSDate timeIntervalSinceReferenceDate] - started;
    check(response != nil && error == nil, @"mcp stdio high log initialize");
    check([response[@"protocolVersion"] isEqual:@"2025-03-26"],
          @"mcp stdio protocol version");
    check(elapsed < 5.0, @"mcp stdio high log bounded");
    error = nil;
    response = [stdio requestMethod:@"tools/list"
                             params:@{}
                            timeout:5.0
                              error:&error];
    check(response != nil && [response[@"tools"] count] == 1,
          @"mcp stdio tools list");
    [stdio close];

    stdio = [[PXRStdioMcpTransport alloc]
        initWithCommand:python args:@[fixture, @"stall"]];
    error = nil;
    started = [NSDate timeIntervalSinceReferenceDate];
    response = [stdio requestMethod:@"initialize"
                             params:@{}
                            timeout:0.4
                              error:&error];
    elapsed = [NSDate timeIntervalSinceReferenceDate] - started;
    check(response == nil && error != nil &&
          [PXRCodeFromError(error) isEqualToString:@"MCP_TIMEOUT"],
          @"mcp stdio read stall timeout");
    check(elapsed < 5.0, @"mcp stdio read stall cleanup bounded");
    [stdio close];

    stdio = [[PXRStdioMcpTransport alloc]
        initWithCommand:python args:@[fixture, @"no-read"]];
    error = nil;
    started = [NSDate timeIntervalSinceReferenceDate];
    response = [stdio requestMethod:@"initialize"
                             params:@{@"blob": PXRTestHugeBlob()}
                            timeout:0.4
                              error:&error];
    elapsed = [NSDate timeIntervalSinceReferenceDate] - started;
    check(response == nil && error != nil &&
          [PXRCodeFromError(error) isEqualToString:@"MCP_TIMEOUT"],
          @"mcp stdio write stall timeout");
    check(elapsed < 5.0, @"mcp stdio write stall cleanup bounded");
    [stdio close];

    stdio = [[PXRStdioMcpTransport alloc]
        initWithCommand:python args:@[fixture, @"exit-write"]];
    error = nil;
    started = [NSDate timeIntervalSinceReferenceDate];
    response = [stdio requestMethod:@"initialize"
                             params:@{@"blob": PXRTestHugeBlob()}
                            timeout:2.0
                              error:&error];
    elapsed = [NSDate timeIntervalSinceReferenceDate] - started;
    check(response == nil && error != nil,
          @"mcp stdio exit during write fails");
    check(elapsed < 5.0, @"mcp stdio exit during write bounded");
    [stdio close];
}

static void PXRTestHttpMcp(void (*check)(BOOL, NSString *)) {
    PXRTestHttpServer *server = [[PXRTestHttpServer alloc]
        initWithHandler:^NSData *(NSString *method, NSString *path,
                                  NSData *body, NSInteger *status,
                                  NSString **contentType) {
            (void)method;
            (void)body;
            if ([path isEqualToString:@"/error-empty"]) {
                *status = 500;
                *contentType = @"application/json";
                return [NSData data];
            }
            if ([path isEqualToString:@"/wrong-id"]) {
                *status = 200;
                *contentType = @"application/json";
                return [@"{\"jsonrpc\":\"2.0\",\"id\":999,"
                         @"\"result\":{\"protocolVersion\":\"2025-03-26\","
                         @"\"serverInfo\":{}}}" dataUsingEncoding:NSUTF8StringEncoding];
            }
            if ([path isEqualToString:@"/sse-wrong-id"]) {
                *status = 200;
                *contentType = @"text/event-stream";
                return [@"data: {\"jsonrpc\":\"2.0\",\"id\":999,"
                         @"\"result\":{}}\n\n" dataUsingEncoding:NSUTF8StringEncoding];
            }
            if ([path isEqualToString:@"/sse-match"]) {
                *status = 200;
                *contentType = @"text/event-stream";
                return [@"data: {\"jsonrpc\":\"2.0\",\"id\":1,"
                         @"\"result\":{\"protocolVersion\":\"2025-03-26\","
                         @"\"serverInfo\":{}}}\n\n"
                        dataUsingEncoding:NSUTF8StringEncoding];
            }
            if ([path isEqualToString:@"/normal"]) {
                *status = 200;
                *contentType = @"application/json";
                return [@"{\"jsonrpc\":\"2.0\",\"id\":1,"
                         @"\"result\":{\"protocolVersion\":\"2025-03-26\","
                         @"\"serverInfo\":{}}}" dataUsingEncoding:NSUTF8StringEncoding];
            }
            *status = 404;
            *contentType = @"application/json";
            return [NSData data];
        }];
    NSError *error = nil;
    check([server start:&error], @"mcp http fixture start");
    if (server.port == 0) return;
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%lu",
        (unsigned long)server.port];

    PXRHttpMcpTransport *http = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/error-empty"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&error];
    check(http != nil, @"mcp http error-empty transport");
    error = nil;
    NSDictionary *response = [http requestMethod:@"initialize"
                                          params:@{}
                                         timeout:5.0
                                           error:&error];
    check(response == nil && error != nil,
          @"mcp http error empty body rejected");
    error = nil;
    check(![http notifyMethod:@"notifications/initialized"
                       params:@{}
                        error:&error] && error != nil,
          @"mcp http notification error rejected");

    http = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/wrong-id"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&error];
    error = nil;
    response = [http requestMethod:@"initialize"
                            params:@{}
                           timeout:5.0
                             error:&error];
    check(response == nil && error != nil,
          @"mcp http json wrong id rejected");

    http = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/sse-wrong-id"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&error];
    error = nil;
    response = [http requestMethod:@"initialize"
                            params:@{}
                           timeout:5.0
                             error:&error];
    check(response == nil && error != nil,
          @"mcp http sse wrong id rejected");

    http = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/sse-match"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&error];
    error = nil;
    response = [http requestMethod:@"initialize"
                            params:@{}
                           timeout:5.0
                             error:&error];
    check(response != nil && error == nil,
          [NSString stringWithFormat:@"mcp http sse matching id accepted (%@)", error.localizedDescription ?: @"nil"]);

    http = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/normal"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&error];
    error = nil;
    response = [http requestMethod:@"initialize"
                            params:@{}
                           timeout:5.0
                             error:&error];
    check(response != nil && error == nil,
          [NSString stringWithFormat:@"mcp http json matching id accepted (%@)", error.localizedDescription ?: @"nil"]);
    [server stop];
}

void runMcpTests(void (*check)(BOOL, NSString *)) {
    FakeMcpTransport *transport = [[FakeMcpTransport alloc] init];
    PXRMcpClient *client = [[PXRMcpClient alloc]
        initWithTransport:transport
          protocolVersion:@"2025-03-26"
            clientVersion:@"0.3.0"
                  timeout:5.0];
    NSError *error = nil;
    check([client start:&error], @"mcp start");
    check([client.protocolVersion isEqual:@"2025-03-26"],
          @"mcp protocol version");
    check([transport.notified isEqual:@"notifications/initialized"],
          @"mcp notify");
    NSArray<NSDictionary<NSString *, id> *> *tools = [client listTools:&error];
    check(tools.count == 1, @"mcp tools");
    check([tools[0][@"name"] isEqual:@"echo"], @"mcp tool name");
    id result = [client callTool:@"echo" arguments:@{@"text": @"hi"} error:&error];
    check([result isEqual:@"http-ok"], @"mcp call");
    [client close];
    check(transport.closed, @"mcp close");

    NSError *rejected = nil;
    PXRHttpMcpTransport *transportRejected = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:@"http://example.com/mcp"
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:5.0
                   error:&rejected];
    check(transportRejected == nil, @"mcp https transport nil");
    check(rejected != nil, @"mcp https error");

    PXRTestStdioMcp(check);
    PXRTestHttpMcp(check);
}
