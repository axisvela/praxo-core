#import "http_fixture.h"

#include <errno.h>
#include <string.h>
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#ifdef _WIN32
typedef SOCKET PXRTestSocket;
typedef int PXRTestSockLen;
#define PXR_TEST_INVALID_SOCKET INVALID_SOCKET
static BOOL PXRTestSocketsReady = NO;
static BOOL PXRTestEnsureSockets(void) {
    if (PXRTestSocketsReady) return YES;
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return NO;
    PXRTestSocketsReady = YES;
    return YES;
}
static void PXRTestCloseSocket(PXRTestSocket socket) {
    closesocket(socket);
}
#else
typedef int PXRTestSocket;
typedef socklen_t PXRTestSockLen;
#define PXR_TEST_INVALID_SOCKET (-1)
static BOOL PXRTestEnsureSockets(void) {
    return YES;
}
static void PXRTestCloseSocket(PXRTestSocket socket) {
    close(socket);
}
#endif

@implementation PXRTestHttpServer {
    PXRTestSocket _listener;
    NSUInteger _port;
    PXRTestHttpHandler _handler;
    NSString *_extraHeaders;
    NSTimeInterval _responseDelay;
    volatile BOOL _stopped;
    volatile BOOL _finished;
}

@synthesize port = _port;
@synthesize extraHeaders = _extraHeaders;
@synthesize responseDelay = _responseDelay;

- (instancetype)initWithHandler:(PXRTestHttpHandler)handler {
    self = [super init];
    if (self != nil) {
        _listener = PXR_TEST_INVALID_SOCKET;
        _handler = [handler copy];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)start:(NSError **)error {
    if (!PXRTestEnsureSockets()) {
        if (error) {
            *error = [NSError errorWithDomain:@"PXRTestHttpServer"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey:
                                         @"socket startup failed"}];
        }
        return NO;
    }
    PXRTestSocket listener = socket(AF_INET, SOCK_STREAM, 0);
    if (listener == PXR_TEST_INVALID_SOCKET) {
        if (error) {
            *error = [NSError errorWithDomain:@"PXRTestHttpServer"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey:
                                         @"socket failed"}];
        }
        return NO;
    }
    int reuse = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR,
               (const char *)&reuse, sizeof(reuse));
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = 0;
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)) != 0) {
        PXRTestCloseSocket(listener);
        if (error) {
            *error = [NSError errorWithDomain:@"PXRTestHttpServer"
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey:
                                         @"bind failed"}];
        }
        return NO;
    }
    PXRTestSockLen length = (PXRTestSockLen)sizeof(address);
    if (getsockname(listener, (struct sockaddr *)&address, &length) != 0) {
        PXRTestCloseSocket(listener);
        if (error) {
            *error = [NSError errorWithDomain:@"PXRTestHttpServer"
                                         code:4
                                     userInfo:@{NSLocalizedDescriptionKey:
                                         @"getsockname failed"}];
        }
        return NO;
    }
    if (listen(listener, 8) != 0) {
        PXRTestCloseSocket(listener);
        if (error) {
            *error = [NSError errorWithDomain:@"PXRTestHttpServer"
                                         code:5
                                     userInfo:@{NSLocalizedDescriptionKey:
                                         @"listen failed"}];
        }
        return NO;
    }
    _listener = listener;
    _port = ntohs(address.sin_port);
    _stopped = NO;
    _finished = NO;
    [NSThread detachNewThreadSelector:@selector(serveThread:)
                             toTarget:self
                           withObject:nil];
    return YES;
}

- (void)stop {
    _stopped = YES;
    PXRTestSocket listener = _listener;
    if (listener != PXR_TEST_INVALID_SOCKET) {
        PXRTestSocket wake = socket(AF_INET, SOCK_STREAM, 0);
        if (wake != PXR_TEST_INVALID_SOCKET) {
            struct sockaddr_in address;
            memset(&address, 0, sizeof(address));
            address.sin_family = AF_INET;
            address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
            address.sin_port = htons((unsigned short)_port);
            connect(wake, (struct sockaddr *)&address, sizeof(address));
            PXRTestCloseSocket(wake);
        }
        PXRTestCloseSocket(listener);
        _listener = PXR_TEST_INVALID_SOCKET;
    }
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while (!_finished && [[NSDate date] compare:deadline] == NSOrderedAscending) {
        [NSThread sleepForTimeInterval:0.01];
    }
}

- (void)sendAll:(NSData *)data to:(PXRTestSocket)client {
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        int sent = (int)send(client, (const char *)bytes,
                             (int)remaining, 0);
        if (sent <= 0) break;
        bytes += sent;
        remaining -= (NSUInteger)sent;
    }
}

- (void)handleClient:(PXRTestSocket)client {
    NSMutableData *raw = [NSMutableData data];
    NSData *separator = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange headerRange = NSMakeRange(NSNotFound, 0);
    while (headerRange.location == NSNotFound) {
        uint8_t buffer[4096];
        int received = (int)recv(client, (char *)buffer, sizeof(buffer), 0);
        if (received <= 0) return;
        [raw appendBytes:buffer length:(NSUInteger)received];
        headerRange = [raw rangeOfData:separator
                              options:0
                                range:NSMakeRange(0, raw.length)];
        if (headerRange.location == NSNotFound && raw.length > 128 * 1024) {
            return;
        }
    }
    NSUInteger headerLength = headerRange.location + headerRange.length;
    NSString *head = [[NSString alloc] initWithBytes:raw.bytes
                                              length:headerLength
                                            encoding:NSUTF8StringEncoding];
    NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"];
    NSString *requestLine = lines.count > 0 ? lines[0] : @"";
    NSArray<NSString *> *parts = [requestLine componentsSeparatedByString:@" "];
    NSString *method = parts.count > 0 ? parts[0] : @"";
    NSString *path = parts.count > 1 ? parts[1] : @"/";
    NSInteger contentLength = 0;
    for (NSUInteger index = 1; index < lines.count; index++) {
        NSString *line = lines[index];
        NSString *lower = line.lowercaseString;
        if (lower.length >= 15 &&
            [lower rangeOfString:@"content-length:"].location == 0) {
            contentLength = [[line substringFromIndex:15]
                stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceCharacterSet]].integerValue;
        }
    }
    NSMutableData *body = [[raw subdataWithRange:
        NSMakeRange(headerLength, raw.length - headerLength)] mutableCopy];
    while ((NSInteger)body.length < contentLength) {
        uint8_t buffer[4096];
        int received = (int)recv(client, (char *)buffer, sizeof(buffer), 0);
        if (received <= 0) break;
        [body appendBytes:buffer length:(NSUInteger)received];
    }
    if (contentLength >= 0 && body.length > (NSUInteger)contentLength) {
        [body setLength:(NSUInteger)contentLength];
    }
    NSInteger status = 200;
    NSString *contentType = @"application/json";
    NSData *responseBody = _handler(method, path, body, &status, &contentType);
    if (responseBody == nil) responseBody = [NSData data];
    if (contentType == nil) contentType = @"application/json";
    if (_responseDelay > 0) {
        [NSThread sleepForTimeInterval:_responseDelay];
    }
    NSMutableString *header = [NSMutableString stringWithFormat:
        @"HTTP/1.1 %ld %@\r\nContent-Type: %@\r\n",
        (long)status, status == 200 ? @"OK" : @"Error", contentType];
    if (_extraHeaders.length > 0) {
        [header appendString:_extraHeaders];
    }
    [header appendFormat:@"Content-Length: %lu\r\nConnection: close\r\n\r\n",
        (unsigned long)responseBody.length];
    NSMutableData *response = [NSMutableData data];
    [response appendData:[header dataUsingEncoding:NSUTF8StringEncoding]];
    [response appendData:responseBody];
    [self sendAll:response to:client];
}

- (void)serveThread:(id)unused {
    @autoreleasepool {
        while (!_stopped) {
            PXRTestSocket client = accept(_listener, NULL, NULL);
            if (client == PXR_TEST_INVALID_SOCKET) break;
            if (_stopped) {
                PXRTestCloseSocket(client);
                break;
            }
            [self handleClient:client];
            PXRTestCloseSocket(client);
        }
        _finished = YES;
    }
}

@end
