#import "PraxoMCP.h"
#import <errno.h>
#import <signal.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#import <windows.h>
#import <io.h>
#else
#import <fcntl.h>
#import <sys/select.h>
#import <sys/time.h>
#import <unistd.h>
#endif
#if defined(__APPLE__)
#import <TargetConditionals.h>
#endif
#ifndef TARGET_OS_IPHONE
#define TARGET_OS_IPHONE 0
#endif

#import "PraxoCore.h"
#import "PraxoHTTP.h"
#import "PraxoJSON.h"

@implementation PXRMcpClient {
    id<PXRMcpTransport> _transport;
    NSString *_requestedVersion;
    NSString *_clientVersion;
    NSTimeInterval _timeout;
    NSString *_protocolVersion;
    NSDictionary<NSString *, id> *_serverInfo;
}

- (instancetype)initWithTransport:(id<PXRMcpTransport>)transport
                  protocolVersion:(NSString *)protocolVersion
                    clientVersion:(NSString *)clientVersion
                          timeout:(NSTimeInterval)timeout {
    self = [super init];
    if (self) {
        _transport = transport;
        _requestedVersion = [protocolVersion copy];
        _clientVersion = [clientVersion copy];
        _timeout = timeout;
        _protocolVersion = @"";
        _serverInfo = @{};
    }
    return self;
}

- (NSString *)protocolVersion {
    return _protocolVersion;
}

- (NSDictionary<NSString *, id> *)serverInfo {
    return _serverInfo;
}

- (BOOL)start:(NSError **)error {
    if (_protocolVersion.length > 0) return YES;
    NSDictionary *params = @{
        @"protocolVersion": _requestedVersion,
        @"capabilities": @{},
        @"clientInfo": @{@"name": @"praxo-core", @"version": _clientVersion},
    };
    NSDictionary *result = [_transport requestMethod:@"initialize"
                                             params:params
                                            timeout:_timeout
                                              error:error];
    if (result == nil) return NO;
    id version = result[@"protocolVersion"];
    if (![version isKindOfClass:[NSString class]] || [version length] == 0) {
        if (error) {
            *error = PXRCoreError(@"MCP_HANDSHAKE",
                @"mcp: initialize returned no protocol version");
        }
        return NO;
    }
    _protocolVersion = [version copy];
    id info = result[@"serverInfo"];
    _serverInfo = [info isKindOfClass:[NSDictionary class]] ? info : @{};
    [_transport notifyMethod:@"notifications/initialized" params:@{} error:NULL];
    return YES;
}

- (NSArray<NSDictionary<NSString *, id> *> *)listTools:(NSError **)error {
    if (![self start:error]) return nil;
    NSMutableArray<NSDictionary<NSString *, id> *> *tools = [NSMutableArray array];
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    NSMutableSet<NSString *> *cursors = [NSMutableSet set];
    NSString *cursor = nil;
    NSUInteger pages = 0;
    while (YES) {
        if (pages >= 256) {
            if (error) {
                *error = PXRCoreError(@"MCP_PAGINATION",
                    @"mcp: tool pagination page limit exceeded");
            }
            return nil;
        }
        pages += 1;
        NSMutableDictionary *params = [NSMutableDictionary dictionary];
        if (cursor != nil) params[@"cursor"] = cursor;
        NSDictionary *result = [_transport requestMethod:@"tools/list"
                                                 params:params
                                                timeout:_timeout
                                                  error:error];
        if (result == nil) return nil;
        id list = result[@"tools"];
        if (![list isKindOfClass:[NSArray class]]) {
            if (error) {
                *error = PXRCoreError(@"MCP_PROTOCOL",
                    @"mcp: tools/list tools must be a list");
            }
            return nil;
        }
        for (id item in list) {
            if (![item isKindOfClass:[NSDictionary class]]) {
                if (error) {
                    *error = PXRCoreError(@"MCP_PROTOCOL",
                        @"mcp: invalid tool definition");
                }
                return nil;
            }
            NSString *name = item[@"name"];
            if (![name isKindOfClass:[NSString class]] || name.length == 0) {
                if (error) {
                    *error = PXRCoreError(@"MCP_PROTOCOL",
                        @"mcp: tool name is required");
                }
                return nil;
            }
            if ([names containsObject:name]) {
                if (error) {
                    *error = PXRCoreError(@"MCP_DUPLICATE_TOOL",
                        [NSString stringWithFormat:@"mcp: duplicate tool %@", name]);
                }
                return nil;
            }
            [names addObject:name];
            [tools addObject:item];
            if (tools.count > 10000) {
                if (error) {
                    *error = PXRCoreError(@"MCP_PAGINATION",
                        @"mcp: tool pagination item limit exceeded");
                }
                return nil;
            }
        }
        id next = result[@"nextCursor"];
        if (![next isKindOfClass:[NSString class]] || [next length] == 0) break;
        if ([cursors containsObject:next]) {
            if (error) {
                *error = PXRCoreError(@"MCP_PAGINATION",
                    @"mcp: repeated tool pagination cursor");
            }
            return nil;
        }
        [cursors addObject:next];
        cursor = next;
    }
    return tools;
}

- (id)callTool:(NSString *)name
     arguments:(NSDictionary<NSString *, id> *)arguments
         error:(NSError **)error {
    if (![self start:error]) return nil;
    NSDictionary *params = @{
        @"name": name,
        @"arguments": arguments ?: @{},
    };
    NSDictionary *result = [_transport requestMethod:@"tools/call"
                                             params:params
                                            timeout:_timeout
                                              error:error];
    if (result == nil) return nil;
    if ([result[@"isError"] boolValue]) {
        if (error) {
            *error = PXRCoreError(@"MCP_TOOL_ERROR",
                [NSString stringWithFormat:@"mcp: tool %@ failed", name]);
        }
        return nil;
    }
    if (result[@"structuredContent"] != nil) {
        return result[@"structuredContent"];
    }
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSArray *content = [result[@"content"] isKindOfClass:[NSArray class]]
        ? result[@"content"] : @[];
    for (id item in content) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        if (![item[@"type"] isEqual:@"text"]) continue;
        if ([item[@"text"] isKindOfClass:[NSString class]]) {
            [texts addObject:item[@"text"]];
        }
    }
    if (texts.count == 0) return [NSNull null];
    if (texts.count == 1) return texts[0];
    return texts;
}

- (void)close {
    [_transport close];
    _protocolVersion = @"";
}

@end

#if !TARGET_OS_IPHONE

@interface PXRMcpStderrDrain : NSObject
@property (nonatomic, strong) NSFileHandle *handle;
@property (nonatomic, assign) BOOL stopped;
- (void)drainThread:(id)unused;
@end

@implementation PXRMcpStderrDrain

- (void)drainThread:(id)unused {
    @autoreleasepool {
        while (!self.stopped) {
            NSData *chunk = nil;
            @try {
                chunk = [self.handle readDataOfLength:4096];
            } @catch (NSException *exception) {
                break;
            }
            if (chunk == nil || chunk.length == 0) break;
        }
    }
}

@end

#ifdef _WIN32
typedef struct {
    HANDLE pipe;
    const void *data;
    DWORD length;
    DWORD written;
    BOOL ok;
    HANDLE done;
} PXRMcpWriteJob;

static DWORD WINAPI PXRMcpWriteThread(LPVOID argument) {
    PXRMcpWriteJob *job = (PXRMcpWriteJob *)argument;
    job->ok = WriteFile(job->pipe, job->data, job->length, &job->written, NULL);
    SetEvent(job->done);
    return 0;
}
#endif

@implementation PXRStdioMcpTransport {
    NSString *_command;
    NSArray<NSString *> *_args;
    NSTask *_task;
    NSFileHandle *_input;
    NSFileHandle *_output;
    NSFileHandle *_errorOutput;
    PXRMcpStderrDrain *_drain;
    NSInteger _nextId;
    BOOL _closed;
}

- (instancetype)initWithCommand:(NSString *)command
                           args:(NSArray<NSString *> *)args {
    self = [super init];
    if (self) {
        _command = [command copy];
        _args = [args copy] ?: @[];
        _nextId = 0;
    }
    return self;
}

- (void)shutdownProcess {
    NSTask *task = _task;
    NSFileHandle *input = _input;
    NSFileHandle *output = _output;
    NSFileHandle *errorOutput = _errorOutput;
    PXRMcpStderrDrain *drain = _drain;
    _task = nil;
    _input = nil;
    _output = nil;
    _errorOutput = nil;
    _drain = nil;
    drain.stopped = YES;
    @try {
        if (input != nil) [input closeFile];
    } @catch (NSException *exception) {
    }
    @try {
        if (output != nil) [output closeFile];
    } @catch (NSException *exception) {
    }
    if (task != nil) {
        @try {
#if !defined(_WIN32)
            pid_t pid = task.processIdentifier;
            if (pid > 0) {
                if (kill(-pid, SIGKILL) != 0) {
                    kill(pid, SIGKILL);
                }
            }
#endif
            [task terminate];
        } @catch (NSException *exception) {
        }
        @try {
            if (task.isRunning) [task waitUntilExit];
        } @catch (NSException *exception) {
        }
    }
    @try {
        if (errorOutput != nil) [errorOutput closeFile];
    } @catch (NSException *exception) {
    }
}

- (void)failClose {
    _closed = YES;
    [self shutdownProcess];
}

- (BOOL)ensureStarted:(NSError **)error {
    if (_closed) {
        if (error) {
            *error = PXRCoreError(@"MCP_CLOSED", @"mcp: transport is closed");
        }
        return NO;
    }
    if (_task != nil) return YES;
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = _command;
    task.arguments = _args;
    NSPipe *inputPipe = [NSPipe pipe];
    NSPipe *outputPipe = [NSPipe pipe];
    NSPipe *errorPipe = [NSPipe pipe];
    task.standardInput = inputPipe;
    task.standardOutput = outputPipe;
    task.standardError = errorPipe;
    @try {
        [task launch];
    } @catch (NSException *exception) {
        @try {
            [inputPipe.fileHandleForWriting closeFile];
            [inputPipe.fileHandleForReading closeFile];
            [outputPipe.fileHandleForWriting closeFile];
            [outputPipe.fileHandleForReading closeFile];
            [errorPipe.fileHandleForWriting closeFile];
            [errorPipe.fileHandleForReading closeFile];
        } @catch (NSException *closeException) {
        }
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT",
                [NSString stringWithFormat:@"mcp: failed to start server: %@",
                    exception.reason ?: @"unknown"]);
        }
        return NO;
    }
    NSFileHandle *input = inputPipe.fileHandleForWriting;
    NSFileHandle *output = outputPipe.fileHandleForReading;
    NSFileHandle *errorOutput = errorPipe.fileHandleForReading;
    @try {
        [inputPipe.fileHandleForReading closeFile];
        [outputPipe.fileHandleForWriting closeFile];
        [errorPipe.fileHandleForWriting closeFile];
    } @catch (NSException *closeException) {
    }
#if !defined(_WIN32)
    static BOOL ignoredPipe = NO;
    if (!ignoredPipe) {
        signal(SIGPIPE, SIG_IGN);
        ignoredPipe = YES;
    }
    int flags = fcntl(input.fileDescriptor, F_GETFL, 0);
    if (flags >= 0) {
        fcntl(input.fileDescriptor, F_SETFL, flags | O_NONBLOCK);
    }
#endif
    _task = task;
    _input = input;
    _output = output;
    _errorOutput = errorOutput;
    PXRMcpStderrDrain *drain = [[PXRMcpStderrDrain alloc] init];
    drain.handle = errorOutput;
    _drain = drain;
    [NSThread detachNewThreadSelector:@selector(drainThread:)
                             toTarget:drain
                           withObject:nil];
    return YES;
}

- (BOOL)waitReadableWithDescriptor:(int)descriptor
                          deadline:(NSTimeInterval)deadline
                             error:(NSError **)error {
    for (;;) {
        NSTimeInterval remaining =
            deadline - [NSDate timeIntervalSinceReferenceDate];
        if (remaining <= 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out");
            }
            return NO;
        }
#if defined(_WIN32)
        HANDLE pipe = (HANDLE)_get_osfhandle(descriptor);
        if (pipe == INVALID_HANDLE_VALUE) {
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: read failed");
            }
            return NO;
        }
        DWORD available = 0;
        if (PeekNamedPipe(pipe, NULL, 0, NULL, &available, NULL)) {
            if (available > 0) return YES;
            DWORD sleepMs = remaining > 0.003 ? 2 : 1;
            Sleep(sleepMs);
        } else {
            DWORD code = GetLastError();
            if (code == ERROR_BROKEN_PIPE || code == ERROR_PIPE_NOT_CONNECTED) {
                return YES;
            }
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: read failed");
            }
            return NO;
        }
#else
        fd_set readable;
        FD_ZERO(&readable);
        FD_SET(descriptor, &readable);
        struct timeval wait;
        wait.tv_sec = (long)remaining;
        wait.tv_usec = (int)((remaining - wait.tv_sec) * 1000000);
        int ready = select(descriptor + 1, &readable, NULL, NULL, &wait);
        if (ready < 0) {
            if (errno == EINTR) continue;
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: read failed");
            }
            return NO;
        }
        if (ready == 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out");
            }
            return NO;
        }
        return YES;
#endif
    }
}

- (BOOL)writeData:(NSData *)data
          deadline:(NSTimeInterval)deadline
             error:(NSError **)error {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    if (remaining == 0) return YES;
    NSTimeInterval left = deadline - [NSDate timeIntervalSinceReferenceDate];
    if (left <= 0) {
        if (error) {
            *error = PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out");
        }
        return NO;
    }
#if defined(_WIN32)
    HANDLE pipe = (HANDLE)_get_osfhandle(_input.fileDescriptor);
    if (pipe == INVALID_HANDLE_VALUE) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
        }
        return NO;
    }
    PXRMcpWriteJob job;
    job.pipe = pipe;
    job.data = bytes;
    job.length = (DWORD)remaining;
    job.written = 0;
    job.ok = FALSE;
    job.done = CreateEvent(NULL, TRUE, FALSE, NULL);
    if (job.done == NULL) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
        }
        return NO;
    }
    HANDLE thread = CreateThread(NULL, 0, PXRMcpWriteThread, &job, 0, NULL);
    if (thread == NULL) {
        CloseHandle(job.done);
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
        }
        return NO;
    }
    double milliseconds = left * 1000.0;
    DWORD waitMs = milliseconds >= (double)(INFINITE - 1)
        ? INFINITE - 1 : (DWORD)milliseconds;
    if (waitMs == 0) waitMs = 1;
    DWORD wait = WaitForSingleObject(job.done, waitMs);
    if (wait == WAIT_OBJECT_0) {
        BOOL ok = job.ok && job.written == job.length;
        CloseHandle(thread);
        CloseHandle(job.done);
        if (!ok && error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
        }
        return ok;
    }
    @try {
        if (_task != nil) [_task terminate];
    } @catch (NSException *exception) {
    }
    WaitForSingleObject(thread, INFINITE);
    CloseHandle(thread);
    CloseHandle(job.done);
    if (error) {
        *error = wait == WAIT_TIMEOUT
            ? PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out")
            : PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
    }
    return NO;
#else
    int descriptor = _input.fileDescriptor;
    while (remaining > 0) {
        left = deadline - [NSDate timeIntervalSinceReferenceDate];
        if (left <= 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out");
            }
            return NO;
        }
        fd_set writable;
        FD_ZERO(&writable);
        FD_SET(descriptor, &writable);
        struct timeval wait;
        wait.tv_sec = (long)left;
        wait.tv_usec = (int)((left - wait.tv_sec) * 1000000);
        int ready = select(descriptor + 1, NULL, &writable, NULL, &wait);
        if (ready < 0) {
            if (errno == EINTR) continue;
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
            }
            return NO;
        }
        if (ready == 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_TIMEOUT", @"mcp: request timed out");
            }
            return NO;
        }
        NSUInteger chunk = remaining > 4096 ? 4096 : remaining;
        ssize_t written = write(descriptor, bytes, chunk);
        if (written < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                continue;
            }
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
            }
            return NO;
        }
        if (written == 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
            }
            return NO;
        }
        bytes += written;
        remaining -= (NSUInteger)written;
    }
    return YES;
#endif
}

- (BOOL)sendMessage:(NSDictionary<NSString *, id> *)message
           deadline:(NSTimeInterval)deadline
              error:(NSError **)error {
    if (![self ensureStarted:error]) return NO;
    NSString *text = PXRJSONText(message, error);
    if (text == nil) return NO;
    NSData *data = [[text stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: write failed");
        }
        return NO;
    }
    if (![self writeData:data deadline:deadline error:error]) {
        [self failClose];
        return NO;
    }
    return YES;
}

- (nullable NSString *)readLineWithDeadline:(NSTimeInterval)deadline
                                      error:(NSError **)error {
    NSMutableData *buffer = [NSMutableData data];
    int descriptor = _output.fileDescriptor;
    while (YES) {
        if (![self waitReadableWithDescriptor:descriptor
                                     deadline:deadline
                                        error:error]) {
            return nil;
        }
        NSData *byte = nil;
        @try {
            byte = [_output readDataOfLength:1];
        } @catch (NSException *exception) {
            if (error) {
                *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: read failed");
            }
            return nil;
        }
        if (byte.length == 0) {
            if (error) {
                *error = PXRCoreError(@"MCP_CLOSED", @"mcp: connection closed");
            }
            return nil;
        }
        uint8_t value = ((const uint8_t *)byte.bytes)[0];
        if (value == '\n') break;
        if (buffer.length >= 8 * 1024 * 1024) {
            if (error) {
                *error = PXRCoreError(@"MCP_PROTOCOL", @"mcp: response line too large");
            }
            return nil;
        }
        if (value != '\r') [buffer appendBytes:&value length:1];
    }
    return [[NSString alloc] initWithData:buffer encoding:NSUTF8StringEncoding];
}

- (NSDictionary<NSString *, id> *)requestMethod:(NSString *)method
                                         params:(NSDictionary<NSString *, id> *)params
                                        timeout:(NSTimeInterval)timeout
                                          error:(NSError **)error {
    NSTimeInterval deadline = [NSDate timeIntervalSinceReferenceDate]
        + (timeout > 0 ? timeout : 30.0);
    _nextId++;
    NSInteger identifier = _nextId;
    NSDictionary *message = @{
        @"jsonrpc": @"2.0",
        @"id": @(identifier),
        @"method": method,
        @"params": params ?: @{},
    };
    if (![self sendMessage:message deadline:deadline error:error]) return nil;
    while (YES) {
        NSString *line = [self readLineWithDeadline:deadline error:error];
        if (line == nil) {
            [self failClose];
            return nil;
        }
        id parsed = nil;
        if (!PXRParseJSONText(line, &parsed, error)) {
            [self failClose];
            return nil;
        }
        if (![parsed isKindOfClass:[NSDictionary class]]) {
            if (error) {
                *error = PXRCoreError(@"MCP_PROTOCOL",
                    @"mcp: invalid JSON-RPC message");
            }
            [self failClose];
            return nil;
        }
        if (![parsed[@"id"] isEqual:@(identifier)]) continue;
        if (parsed[@"error"] != nil) {
            if (error) {
                *error = PXRCoreError(@"MCP_RPC",
                    [NSString stringWithFormat:@"mcp: %@ failed", method]);
            }
            return nil;
        }
        id result = parsed[@"result"];
        return [result isKindOfClass:[NSDictionary class]] ? result : @{};
    }
}

- (BOOL)notifyMethod:(NSString *)method
              params:(NSDictionary<NSString *, id> *)params
               error:(NSError **)error {
    NSDictionary *message = @{
        @"jsonrpc": @"2.0",
        @"method": method,
        @"params": params ?: @{},
    };
    NSTimeInterval deadline = [NSDate timeIntervalSinceReferenceDate] + 30.0;
    return [self sendMessage:message deadline:deadline error:error];
}

- (void)close {
    if (_closed) return;
    _closed = YES;
    [self shutdownProcess];
}

@end

#else

@implementation PXRStdioMcpTransport

- (instancetype)initWithCommand:(NSString *)command
                           args:(NSArray<NSString *> *)args {
    return [super init];
}

- (nullable NSDictionary<NSString *, id> *)requestMethod:(NSString *)method
                                                   params:(NSDictionary<NSString *, id> *)params
                                                  timeout:(NSTimeInterval)timeout
                                                    error:(NSError **)error {
    if (error) {
        *error = PXRCoreError(@"MCP_TRANSPORT",
            @"mcp: stdio transport is unavailable on this platform");
    }
    return nil;
}

- (BOOL)notifyMethod:(NSString *)method
              params:(NSDictionary<NSString *, id> *)params
               error:(NSError **)error {
    if (error) {
        *error = PXRCoreError(@"MCP_TRANSPORT",
            @"mcp: stdio transport is unavailable on this platform");
    }
    return NO;
}

- (void)close {
}

@end

#endif

@implementation PXRHttpMcpTransport {
    NSString *_endpoint;
    NSDictionary<NSString *, NSString *> *_headers;
    NSString *_protocolVersion;
    NSString *_sessionId;
    NSInteger _nextId;
    NSTimeInterval _timeout;
    BOOL _closed;
}

- (nullable instancetype)initWithEndpoint:(NSString *)endpoint
                                  headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                          protocolVersion:(NSString *)protocolVersion
                                  timeout:(NSTimeInterval)timeout
                                    error:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    NSURL *url = [NSURL URLWithString:endpoint];
    NSString *scheme = url.scheme.lowercaseString;
    if (url == nil || (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"])) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT", @"mcp: invalid HTTP endpoint");
        }
        return nil;
    }
    BOOL isHttp = [scheme isEqualToString:@"http"];
    BOOL loop = [self.class isLoopback:url.host];
    if (isHttp && !loop) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT",
                @"mcp: HTTP endpoint must use HTTPS");
        }
        return nil;
    }
    _endpoint = [endpoint copy];
    _headers = [headers copy] ?: @{};
    _protocolVersion = [protocolVersion copy];
    _timeout = timeout;
    _sessionId = @"";
    return self;
}

- (NSDictionary<NSString *, id> *)requestMethod:(NSString *)method
                                         params:(NSDictionary<NSString *, id> *)params
                                        timeout:(NSTimeInterval)timeout
                                          error:(NSError **)error {
    if (_closed) {
        if (error) *error = PXRCoreError(@"MCP_CLOSED", @"mcp: client is closed");
        return nil;
    }
    _nextId++;
    NSInteger identifier = _nextId;
    NSDictionary *message = @{
        @"jsonrpc": @"2.0",
        @"id": @(identifier),
        @"method": method,
        @"params": params ?: @{},
    };
    NSDictionary *response = [self post:message timeout:timeout error:error];
    if (response == nil) return nil;
    if (response[@"error"] != nil) {
        if (error) {
            *error = PXRCoreError(@"MCP_RPC",
                [NSString stringWithFormat:@"mcp: %@ failed", method]);
        }
        return nil;
    }
    id result = response[@"result"];
    return [result isKindOfClass:[NSDictionary class]] ? result : @{};
}

- (BOOL)notifyMethod:(NSString *)method
              params:(NSDictionary<NSString *, id> *)params
               error:(NSError **)error {
    if (_closed) return YES;
    NSDictionary *message = @{
        @"jsonrpc": @"2.0",
        @"method": method,
        @"params": params ?: @{},
    };
    return [self post:message timeout:_timeout error:error] != nil;
}

- (void)close {
    if (_closed) return;
    _closed = YES;
    if (_sessionId.length == 0) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:_endpoint]];
    request.HTTPMethod = @"DELETE";
    request.timeoutInterval = _timeout;
    [self applyHeaders:request];
    (void)PXRHTTPFetch(request, 64UL * 1024UL, 64UL * 1024UL,
        @"MCP_TRANSPORT", @"mcp", NULL, NULL);
}

- (NSDictionary<NSString *, id> *)post:(NSDictionary<NSString *, id> *)message
                               timeout:(NSTimeInterval)timeout
                                 error:(NSError **)error {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:_endpoint]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = timeout;
    [self applyHeaders:request];
    NSError *jsonError = nil;
    NSString *text = PXRJSONText(message, &jsonError);
    if (text == nil) {
        if (error) *error = jsonError;
        return nil;
    }
    request.HTTPBody = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSHTTPURLResponse *response = nil;
    NSError *sendError = nil;
    NSData *data = PXRHTTPFetch(request, 64UL * 1024UL * 1024UL,
        64UL * 1024UL, @"MCP_TRANSPORT", @"mcp", &response, &sendError);
    if (sendError != nil) {
        if (error) {
            NSString *detail = sendError.localizedDescription ?: @"";
            BOOL timedOut = [PXRCodeFromError(sendError) isEqualToString:@"MCP_TIMEOUT"]
                || ([sendError.domain isEqualToString:NSURLErrorDomain]
                    && sendError.code == NSURLErrorTimedOut)
                || [detail.lowercaseString rangeOfString:@"timed out"].location != NSNotFound
                || [detail.lowercaseString rangeOfString:@"timeout"].location != NSNotFound;
            *error = PXRCoreError(timedOut ? @"MCP_TIMEOUT" : @"MCP_TRANSPORT",
                [NSString stringWithFormat:@"mcp: HTTP transport failed: %@", detail]);
        }
        return nil;
    }
    NSInteger status = response.statusCode;
    NSUInteger limit = (status >= 200 && status < 300)
        ? 64UL * 1024UL * 1024UL : 64UL * 1024UL;
    if (data.length > limit) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT",
                                  @"mcp: HTTP response exceeds size limit");
        }
        return nil;
    }
    NSString *session = [self header:response name:@"mcp-session-id"];
    if (session.length > 0) _sessionId = session;
    if (status < 200 || status >= 300) {
        if (error) {
            *error = PXRCoreError(@"MCP_TRANSPORT",
                [NSString stringWithFormat:@"mcp: HTTP %ld", (long)status]);
        }
        return nil;
    }
    NSString *body = data != nil
        ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        : @"";
    NSNumber *identifier = [message[@"id"] isKindOfClass:[NSNumber class]]
        ? message[@"id"] : nil;
    if (status == 202 || status == 204 || body.length == 0) {
        if (identifier != nil) {
            if (error) {
                *error = PXRCoreError(@"MCP_PROTOCOL",
                    @"mcp: response missing for request");
            }
            return nil;
        }
        return @{};
    }
    if (identifier == nil) {
        if (error) {
            *error = PXRCoreError(@"MCP_PROTOCOL",
                @"mcp: unexpected response for notification");
        }
        return nil;
    }
    NSString *contentType = [self header:response name:@"content-type"];
    id decoded = nil;
    if ([contentType.lowercaseString rangeOfString:@"text/event-stream"].location != NSNotFound) {
        decoded = [self parseSSE:body identifier:identifier error:error];
    } else {
        if (!PXRParseJSONText(body, &decoded, error)) return nil;
    }
    if (![decoded isKindOfClass:[NSDictionary class]]) {
        if (error && *error == nil) {
            *error = PXRCoreError(@"MCP_PROTOCOL",
                @"mcp: invalid JSON-RPC response");
        }
        return nil;
    }
    if (![decoded[@"id"] isEqual:identifier]) {
        if (error) {
            *error = PXRCoreError(@"MCP_PROTOCOL",
                @"mcp: response id did not match request");
        }
        return nil;
    }
    id result = decoded[@"result"];
    if ([result isKindOfClass:[NSDictionary class]]) {
        id version = result[@"protocolVersion"];
        if ([version isKindOfClass:[NSString class]] && [version length] > 0) {
            _protocolVersion = [version copy];
        }
    }
    return decoded;
}

- (void)applyHeaders:(NSMutableURLRequest *)request {
    [request setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    [request setValue:@"application/json, text/event-stream"
        forHTTPHeaderField:@"accept"];
    [request setValue:_protocolVersion
        forHTTPHeaderField:@"mcp-protocol-version"];
    if (_sessionId.length > 0) {
        [request setValue:_sessionId forHTTPHeaderField:@"mcp-session-id"];
    }
    for (NSString *key in _headers) {
        [request setValue:_headers[key] forHTTPHeaderField:key];
    }
}

- (NSString *)header:(NSHTTPURLResponse *)response name:(NSString *)name {
    for (NSString *key in response.allHeaderFields) {
        if ([key.lowercaseString isEqual:name.lowercaseString]) {
            return [response.allHeaderFields[key] description];
        }
    }
    return @"";
}

- (nullable id)parseSSE:(NSString *)body
             identifier:(nullable NSNumber *)identifier
                  error:(NSError **)error {
    if (identifier == nil) {
        if (error) {
            *error = PXRCoreError(@"MCP_PROTOCOL",
                @"mcp: response id is required");
        }
        return nil;
    }
    NSString *normalized = [body stringByReplacingOccurrencesOfString:@"\r\n"
                                                            withString:@"\n"];
    NSArray<NSString *> *events = [normalized componentsSeparatedByString:@"\n\n"];
    for (NSString *event in events) {
        NSMutableArray<NSString *> *data = [NSMutableArray array];
        for (NSString *line in [event componentsSeparatedByString:@"\n"]) {
            if (PXRStringHasPrefix(line, @":")) continue;
            if (PXRStringHasPrefix(line, @"data:")) {
                NSString *value = [line substringFromIndex:5];
                [data addObject:[value stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceCharacterSet]]];
            }
        }
        if (data.count == 0) continue;
        id decoded = nil;
        if (!PXRParseJSONText([data componentsJoinedByString:@"\n"], &decoded, error)) {
            return nil;
        }
        if ([decoded isKindOfClass:[NSDictionary class]] &&
            [decoded[@"id"] isEqual:identifier]) {
            return decoded;
        }
    }
    if (error) {
        *error = PXRCoreError(@"MCP_PROTOCOL",
            @"mcp: SSE response id did not match request");
    }
    return nil;
}

+ (BOOL)isLoopback:(nullable NSString *)host {
    if (host == nil) return NO;
    NSString *value = [host lowercaseString];
    if ([value isEqualToString:@"localhost"]) return YES;
    if ([value isEqualToString:@"127.0.0.1"]) return YES;
    if ([value isEqualToString:@"::1"]) return YES;
    if (PXRStringHasPrefix(value, @"127.")) return YES;
    return NO;
}

@end
