#import "PraxoHTTP.h"

#import "PraxoCore.h"

@interface PXRHTTPLoader : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic, strong) NSMutableData *body;
@property (nonatomic, assign) NSUInteger successLimit;
@property (nonatomic, assign) NSUInteger errorLimit;
@property (nonatomic, assign) NSUInteger currentLimit;
@property (nonatomic, assign) BOOL exceeded;
@property (nonatomic, assign) BOOL redirected;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, strong, nullable) NSHTTPURLResponse *response;
@property (nonatomic, strong, nullable) NSError *failure;
@property (nonatomic, unsafe_unretained, nullable) NSURLConnection *connection;
- (void)cancel;
@end

@implementation PXRHTTPLoader

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _body = [NSMutableData data];
    }
    return self;
}

- (void)cancel {
    self.finished = YES;
    NSURLConnection *connection = self.connection;
    self.connection = nil;
    [connection cancel];
}

- (NSURLRequest *)connection:(NSURLConnection *)connection
             willSendRequest:(NSURLRequest *)request
            redirectResponse:(NSURLResponse *)redirectResponse {
    if (redirectResponse != nil) {
        self.redirected = YES;
        [self cancel];
        return nil;
    }
    return request;
}

- (void)connection:(NSURLConnection *)connection
    didReceiveResponse:(NSURLResponse *)response {
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        self.response = (NSHTTPURLResponse *)response;
    }
    NSInteger status = self.response != nil ? self.response.statusCode : 0;
    self.currentLimit = (status >= 200 && status < 300)
        ? self.successLimit : self.errorLimit;
    [self.body setLength:0];
    long long expected = response.expectedContentLength;
    if (expected > 0 && (unsigned long long)expected > self.currentLimit) {
        self.exceeded = YES;
        [self cancel];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    if (self.finished) {
        return;
    }
    NSUInteger used = self.body.length;
    if (used > self.currentLimit || data.length > self.currentLimit - used) {
        self.exceeded = YES;
        [self cancel];
        return;
    }
    [self.body appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    self.connection = nil;
    self.finished = YES;
}

- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if (!self.exceeded && !self.redirected) {
        self.failure = error;
    }
    self.connection = nil;
    self.finished = YES;
}

@end

NSData *PXRHTTPFetch(
    NSURLRequest *request,
    NSUInteger successLimit,
    NSUInteger errorLimit,
    NSString *errorCode,
    NSString *provider,
    NSHTTPURLResponse **response,
    NSError **error) {
    if (response != NULL) {
        *response = nil;
    }
    PXRHTTPLoader *loader = [[PXRHTTPLoader alloc] init];
    loader.successLimit = successLimit;
    loader.errorLimit = errorLimit;
    loader.currentLimit = successLimit;
    NSURLConnection *connection = [[NSURLConnection alloc]
        initWithRequest:request delegate:loader startImmediately:YES];
    if (connection == nil) {
        if (error != NULL) {
            *error = PXRCoreError(errorCode,
                [provider stringByAppendingString:@": request failed"]);
        }
        return nil;
    }
    loader.connection = connection;
    NSTimeInterval timeout = request.timeoutInterval > 0
        ? request.timeoutInterval : 60.0;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout + 5.0];
    while (!loader.finished) {
        if ([[NSDate date] compare:deadline] != NSOrderedAscending) {
            loader.failure = PXRCoreError(errorCode,
                [provider stringByAppendingString:@": request timed out"]);
            [loader cancel];
            break;
        }
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    loader.connection = nil;
    if (loader.exceeded) {
        if (error != NULL) {
            *error = PXRCoreError(errorCode,
                [provider stringByAppendingString:@": response exceeds size limit"]);
        }
        return nil;
    }
    if (loader.redirected) {
        if (error != NULL) {
            *error = PXRCoreError(errorCode,
                [provider stringByAppendingString:@": redirect rejected"]);
        }
        return nil;
    }
    if (loader.failure != nil) {
        if (error != NULL) {
            *error = loader.failure;
        }
        return nil;
    }
    if (response != NULL) {
        *response = loader.response;
    }
    return loader.body;
}
