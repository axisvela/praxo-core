#import <Foundation/Foundation.h>

#import "PraxoCore.h"
#import "PraxoHTTP.h"
#import "PraxoOpenAI.h"
#import "PraxoAnthropic.h"
#import "PraxoGemini.h"
#import "PraxoHarmovela.h"
#import "PraxoOtel.h"
#import "PraxoMCP.h"
#import "http_fixture.h"

static NSData *PXRHttpDefaultJSON(id value) {
    NSString *text = PXRJSONText(value, nil);
    return [text dataUsingEncoding:NSUTF8StringEncoding];
}

static NSData *PXRHttpDefaultSuccess(
    NSString *method,
    NSString *path,
    NSData *body,
    NSInteger *status,
    NSString **contentType) {
    (void)method;
    *contentType = @"application/json";
    if ([path isEqualToString:@"/chat/completions"]) {
        *status = 200;
        return PXRHttpDefaultJSON(@{
            @"choices": @[@{@"message": @{@"content": @"hello"}}],
        });
    }
    if ([path isEqualToString:@"/v1/messages"]) {
        *status = 200;
        return PXRHttpDefaultJSON(@{
            @"content": @[@{@"type": @"text", @"text": @"hello"}],
            @"stop_reason": @"end_turn",
        });
    }
    if ([path isEqualToString:@"/v1beta/models/test:generateContent"]) {
        *status = 200;
        return PXRHttpDefaultJSON(@{
            @"candidates": @[@{@"content": @{@"parts": @[@{@"text": @"hello"}]},
                               @"finishReason": @"STOP"}],
        });
    }
    if ([path isEqualToString:@"/events"] ||
        [path isEqualToString:@"/v1/traces"] ||
        [path isEqualToString:@"/v1/metrics"]) {
        *status = 204;
        return [NSData data];
    }
    if ([path isEqualToString:@"/mcp"]) {
        id message = nil;
        NSError *jsonError = nil;
        NSString *text = [[NSString alloc] initWithData:body
                                               encoding:NSUTF8StringEncoding];
        PXRParseJSONText(text ?: @"", &message, &jsonError);
        NSString *rpc = [message isKindOfClass:[NSDictionary class]]
            ? message[@"method"] : nil;
        if ([rpc isEqualToString:@"notifications/initialized"]) {
            *status = 202;
            return [NSData data];
        }
        NSDictionary *result = @{};
        if ([rpc isEqualToString:@"tools/list"]) {
            result = @{@"tools": @[@{
                @"name": @"echo",
                @"description": @"Echo",
                @"inputSchema": @{@"type": @"object"},
            }]};
        } else if ([rpc isEqualToString:@"initialize"]) {
            result = @{
                @"protocolVersion": @"2025-03-26",
                @"capabilities": @{@"tools": @{}},
                @"serverInfo": @{@"name": @"fixture", @"version": @"1"},
            };
        }
        *status = 200;
        NSMutableDictionary *response = [@{
            @"jsonrpc": @"2.0",
            @"result": result,
        } mutableCopy];
        if ([message isKindOfClass:[NSDictionary class]] &&
            message[@"id"] != nil) {
            response[@"id"] = message[@"id"];
        }
        return PXRHttpDefaultJSON(response);
    }
    *status = 404;
    *contentType = @"text/plain";
    return [NSData data];
}

void runHttpDefaultTests(void (*check)(BOOL, NSString *)) {
    NSError *error = nil;
    PXRTestHttpServer *server = [[PXRTestHttpServer alloc] initWithHandler:
        ^NSData *(NSString *method, NSString *path, NSData *body,
                  NSInteger *status, NSString **contentType) {
            return PXRHttpDefaultSuccess(method, path, body, status, contentType);
        }];
    check([server start:&error], @"http default success fixture start");
    if (server.port == 0) return;
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%lu",
        (unsigned long)server.port];
    NSDictionary *request = PXRRequestCreate(
        @[PXRMessageCreate(@"user", @"hi")], @[]);
    NSDictionary *response = nil;

    error = nil;
    BOOL ok = PXROpenAIGenerate(base, @"test", @"key", request, nil,
                                &response, &error);
    check(ok && error == nil, @"openai default transport loopback success");
    check([response[@"message"][@"content"] isEqualToString:@"hello"],
          @"openai default transport loopback content");

    error = nil;
    response = nil;
    ok = PXRAnthropicGenerate(base, @"test", @"key", @"2023-06-01", 128,
                              request, nil, &response, &error);
    check(ok && error == nil, @"anthropic default transport loopback success");
    check([response[@"message"][@"content"] isEqualToString:@"hello"],
          @"anthropic default transport loopback content");

    error = nil;
    response = nil;
    ok = PXRGeminiGenerate(base, @"test", @"key", 0, request, nil,
                           &response, &error);
    check(ok && error == nil, @"gemini default transport loopback success");
    check([response[@"message"][@"content"] isEqualToString:@"hello"],
          @"gemini default transport loopback content");

    NSDictionary *event = PXREventCreate(@"tool.call", @"s1", @"run-1",
                                         @{@"name": @"echo"});
    error = nil;
    ok = PXRHarmovelaSend(base, event, @"praxo-core", @"0.2",
                          nil, nil, &error);
    check(ok && error == nil, @"harmovela default transport loopback success");

    error = nil;
    ok = PXROtelSend([base stringByAppendingString:@"/v1/traces"], event,
                     @"checkout", @[], nil, nil, &error);
    check(ok && error == nil, @"otel default transport loopback success");

    error = nil;
    NSDictionary *labels = @{
        @"code": @"AGENT_MAX_STEPS",
        @"category": @"resource",
        @"operation": @"run.execute",
    };
    ok = PXROtelMetricsSend([base stringByAppendingString:@"/v1/metrics"],
                            labels, @"checkout", nil, nil, &error);
    check(ok && error == nil, @"otel metrics default transport loopback success");

    error = nil;
    PXRHttpMcpTransport *mcpTransport = [[PXRHttpMcpTransport alloc]
        initWithEndpoint:[base stringByAppendingString:@"/mcp"]
                 headers:nil
         protocolVersion:@"2025-03-26"
                 timeout:2.0
                   error:&error];
    check(mcpTransport != nil && error == nil,
          @"mcp default transport loopback init");
    if (mcpTransport != nil) {
        PXRMcpClient *client = [[PXRMcpClient alloc]
            initWithTransport:mcpTransport
              protocolVersion:@"2025-03-26"
                clientVersion:@"0.3.0"
                      timeout:2.0];
        error = nil;
        check([client start:&error] && error == nil,
              @"mcp default transport loopback start");
        error = nil;
        NSArray *tools = [client listTools:&error];
        check(tools.count == 1 &&
              [tools[0][@"name"] isEqualToString:@"echo"] && error == nil,
              @"mcp default transport loopback tools");
        [client close];
    }
    [server stop];

    __block NSInteger redirectRequests = 0;
    __block NSInteger targetRequests = 0;
    PXRTestHttpServer *redirectServer = [[PXRTestHttpServer alloc] initWithHandler:
        ^NSData *(NSString *method, NSString *path, NSData *body,
                  NSInteger *status, NSString **contentType) {
            (void)method;
            (void)body;
            redirectRequests++;
            *contentType = @"text/plain";
            if ([path isEqualToString:@"/target"]) {
                targetRequests++;
                *status = 200;
                return [NSData data];
            }
            *status = 302;
            return [NSData data];
        }];
    error = nil;
    check([redirectServer start:&error], @"http default redirect fixture start");
    if (redirectServer.port > 0) {
        NSString *redirectBase = [NSString stringWithFormat:
            @"http://127.0.0.1:%lu", (unsigned long)redirectServer.port];
        redirectServer.extraHeaders = [NSString stringWithFormat:
            @"Location: %@/target\r\n", redirectBase];

        NSInteger before = redirectRequests;
        error = nil;
        response = nil;
        ok = PXROpenAIGenerate(redirectBase, @"test", @"key", request, nil,
                               &response, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"openai default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        response = nil;
        ok = PXRAnthropicGenerate(redirectBase, @"test", @"key", @"2023-06-01",
                                  128, request, nil, &response, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"anthropic default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        response = nil;
        ok = PXRGeminiGenerate(redirectBase, @"test", @"key", 0, request, nil,
                               &response, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"gemini default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        ok = PXRHarmovelaSend(redirectBase, event, @"praxo-core", @"0.2",
                              nil, nil, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"HARMOVELA_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"harmovela default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        ok = PXROtelSend([redirectBase stringByAppendingString:@"/v1/traces"],
                         event, @"checkout", @[], nil, nil, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"OTEL_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"otel default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        ok = PXROtelMetricsSend([redirectBase stringByAppendingString:@"/v1/metrics"],
                                labels, @"checkout", nil, nil, &error);
        check(!ok && [PXRCodeFromError(error) isEqualToString:@"OTEL_HTTP"] &&
              redirectRequests == before + 1 && targetRequests == 0,
              @"otel metrics default transport refuses redirect");

        before = redirectRequests;
        error = nil;
        mcpTransport = [[PXRHttpMcpTransport alloc]
            initWithEndpoint:[redirectBase stringByAppendingString:@"/mcp"]
                     headers:nil
             protocolVersion:@"2025-03-26"
                     timeout:2.0
                       error:&error];
        if (mcpTransport != nil) {
            PXRMcpClient *client = [[PXRMcpClient alloc]
                initWithTransport:mcpTransport
                  protocolVersion:@"2025-03-26"
                    clientVersion:@"0.3.0"
                          timeout:2.0];
            error = nil;
            check(![client start:&error] &&
                  [PXRCodeFromError(error) isEqualToString:@"MCP_TRANSPORT"] &&
                  redirectRequests == before + 1 && targetRequests == 0,
                  @"mcp default transport refuses redirect");
        } else {
            check(NO, @"mcp default transport redirect fixture init");
        }
        [redirectServer stop];
    }

    PXRTestHttpServer *budgetServer = [[PXRTestHttpServer alloc] initWithHandler:
        ^NSData *(NSString *method, NSString *path, NSData *body,
                  NSInteger *status, NSString **contentType) {
            (void)method;
            (void)body;
            *contentType = @"application/octet-stream";
            if ([path isEqualToString:@"/big"]) {
                *status = 503;
                return [@"0123456789abcdef0123456789abcdef"
                    dataUsingEncoding:NSUTF8StringEncoding];
            }
            *status = 200;
            return [@"0123456789abcdef" dataUsingEncoding:NSUTF8StringEncoding];
        }];
    error = nil;
    check([budgetServer start:&error], @"http default budget fixture start");
    if (budgetServer.port > 0) {
        NSString *budgetBase = [NSString stringWithFormat:
            @"http://127.0.0.1:%lu", (unsigned long)budgetServer.port];
        NSMutableURLRequest *exactRequest = [NSMutableURLRequest
            requestWithURL:[NSURL URLWithString:
                [budgetBase stringByAppendingString:@"/exact"]]];
        exactRequest.timeoutInterval = 2.0;
        error = nil;
        NSData *exact = PXRHTTPFetch(exactRequest, 16, 16, @"PROVIDER_HTTP",
                                     @"fixture", NULL, &error);
        check(exact.length == 16 && error == nil,
              @"default transport accepts exact response limit");

        error = nil;
        NSData *overflow = PXRHTTPFetch(exactRequest, 15, 15, @"PROVIDER_HTTP",
                                        @"fixture", NULL, &error);
        check(overflow == nil &&
              [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              [error.localizedDescription containsString:@"exceeds size limit"],
              @"default transport rejects success body overflow");

        NSMutableURLRequest *bigRequest = [NSMutableURLRequest
            requestWithURL:[NSURL URLWithString:
                [budgetBase stringByAppendingString:@"/big"]]];
        bigRequest.timeoutInterval = 2.0;
        error = nil;
        NSData *errorBody = PXRHTTPFetch(bigRequest, 64, 16, @"PROVIDER_HTTP",
                                         @"fixture", NULL, &error);
        check(errorBody == nil &&
              [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              [error.localizedDescription containsString:@"exceeds size limit"],
              @"default transport bounds error body");
        [budgetServer stop];
    }

    PXRTestHttpServer *slowServer = [[PXRTestHttpServer alloc] initWithHandler:
        ^NSData *(NSString *method, NSString *path, NSData *body,
                  NSInteger *status, NSString **contentType) {
            (void)method;
            (void)path;
            (void)body;
            *status = 200;
            *contentType = @"application/json";
            return [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
        }];
    error = nil;
    check([slowServer start:&error], @"http default timeout fixture start");
    if (slowServer.port > 0) {
        slowServer.responseDelay = 0.6;
        NSString *slowBase = [NSString stringWithFormat:
            @"http://127.0.0.1:%lu", (unsigned long)slowServer.port];
        NSMutableURLRequest *slowRequest = [NSMutableURLRequest
            requestWithURL:[NSURL URLWithString:
                [slowBase stringByAppendingString:@"/slow"]]];
        slowRequest.timeoutInterval = 0.15;
        NSDate *started = [NSDate date];
        error = nil;
        NSData *timedOut = PXRHTTPFetch(slowRequest, 1024, 1024,
                                        @"PROVIDER_HTTP", @"fixture", NULL, &error);
        NSTimeInterval elapsed = [[NSDate date] timeIntervalSinceDate:started];
        check(timedOut == nil &&
              [PXRCodeFromError(error) isEqualToString:@"PROVIDER_HTTP"] &&
              elapsed < 8.0,
              @"default transport classifies timeout");

        started = [NSDate date];
        error = nil;
        mcpTransport = [[PXRHttpMcpTransport alloc]
            initWithEndpoint:[slowBase stringByAppendingString:@"/mcp"]
                     headers:nil
             protocolVersion:@"2025-03-26"
                     timeout:0.15
                       error:&error];
        BOOL mcpTimedOut = NO;
        if (mcpTransport != nil) {
            PXRMcpClient *client = [[PXRMcpClient alloc]
                initWithTransport:mcpTransport
                  protocolVersion:@"2025-03-26"
                    clientVersion:@"0.3.0"
                          timeout:0.15];
            error = nil;
            BOOL startedOk = [client start:&error];
            mcpTimedOut = !startedOk &&
                [PXRCodeFromError(error) isEqualToString:@"MCP_TIMEOUT"];
        }
        elapsed = [[NSDate date] timeIntervalSinceDate:started];
        check(mcpTimedOut && elapsed < 8.0,
              @"mcp default transport classifies timeout");
        [slowServer stop];
    }
}
