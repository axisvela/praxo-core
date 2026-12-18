#import "PraxoPluginProcess.h"

#import <stdlib.h>
#import <string.h>

typedef struct {
    const char *plugin_id;
    const char *path;
    const char *const *args;
    int arg_count;
    const char *token;
    int start_timeout_ms;
    int invoke_timeout_ms;
} PXRPluginProcessConfigABI;

extern void *px_plugin_process_start(const PXRPluginProcessConfigABI *config,
                                     const char **error);
extern int px_plugin_process_invoke(void *host,
                                    const char *service,
                                    const char *method,
                                    const unsigned char *payload,
                                    size_t payload_length,
                                    unsigned char **response,
                                    size_t *response_length,
                                    const char **error);
extern void px_plugin_process_stop(void *host);
extern void px_plugin_process_free(void *host);
extern int px_plugin_process_is_active(const void *host);

NSString *const PXRPluginProcessErrorDomain = @"PraxoPluginProcess";

static int PXRPluginTimeoutMilliseconds(double seconds) {
    if (!(seconds > 0)) return 0;
    double milliseconds = seconds * 1000.0;
    if (milliseconds >= 2147483647.0) return 2147483647;
    int value = (int)milliseconds;
    if ((double)value < milliseconds) value++;
    return value > 0 ? value : 1;
}

@implementation PXRPluginProcessConfig

- (instancetype)initWithPluginId:(NSString *)pluginId
                            path:(NSString *)path {
    self = [super init];
    if (self != nil) {
        _pluginId = [pluginId copy];
        _path = [path copy];
        _argument = @"";
        _token = @"";
        _startTimeout = 10.0;
        _invokeTimeout = 30.0;
    }
    return self;
}

@end

@implementation PXRPluginProcess {
    PXRPluginProcessConfig *_config;
    void *_handle;
    BOOL _active;
}

- (instancetype)initWithConfig:(PXRPluginProcessConfig *)config {
    self = [super init];
    if (self != nil) {
        _config = config;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isActive {
    return _active;
}

static NSError *PXRPluginError(NSString *message) {
    return [NSError errorWithDomain:PXRPluginProcessErrorDomain
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (BOOL)start:(NSError **)error {
    if (_handle != NULL) {
        if (error != NULL) {
            *error = PXRPluginError(@"plugin: host already started");
        }
        return NO;
    }
    const char *argument = _config.argument != nil
        ? _config.argument.UTF8String : NULL;
    const char *args[1];
    int argCount = 0;
    if (argument != NULL) {
        args[0] = argument;
        argCount = 1;
    }
    PXRPluginProcessConfigABI config = {
        _config.pluginId.UTF8String,
        _config.path.UTF8String,
        args,
        argCount,
        _config.token.UTF8String,
        PXRPluginTimeoutMilliseconds(_config.startTimeout),
        PXRPluginTimeoutMilliseconds(_config.invokeTimeout),
    };
    const char *detail = NULL;
    void *handle = px_plugin_process_start(&config, &detail);
    if (handle == NULL) {
        if (error != NULL) {
            NSString *message = detail != NULL
                ? [NSString stringWithUTF8String:detail]
                : @"plugin: start failed";
            *error = PXRPluginError(message ?: @"plugin: start failed");
        }
        return NO;
    }
    _handle = handle;
    _active = YES;
    return YES;
}

- (NSString *)invoke:(NSString *)service
              method:(NSString *)method
             payload:(NSString *)payload
               error:(NSError **)error {
    if (!_active || _handle == NULL) {
        if (error != NULL) {
            *error = PXRPluginError(@"plugin: host is not active");
        }
        return nil;
    }
    const char *payloadText = payload != nil ? payload.UTF8String : "";
    unsigned char *result = NULL;
    size_t resultLength = 0;
    const char *detail = NULL;
    int ok = px_plugin_process_invoke(
        _handle, service.UTF8String, method.UTF8String,
        (const unsigned char *)payloadText, strlen(payloadText),
        &result, &resultLength, &detail);
    if (ok == 0) {
        if (px_plugin_process_is_active(_handle) == 0) {
            _active = NO;
        }
        if (error != NULL) {
            NSString *message = detail != NULL
                ? [NSString stringWithUTF8String:detail]
                : @"plugin: invoke failed";
            *error = PXRPluginError(message ?: @"plugin: invoke failed");
        }
        free(result);
        return nil;
    }
    NSString *text = nil;
    if (resultLength > 0) {
        text = [[NSString alloc] initWithBytes:result
                                        length:resultLength
                                      encoding:NSUTF8StringEncoding];
    } else {
        text = @"";
    }
    free(result);
    if (text == nil) {
        if (error != NULL) {
            *error = PXRPluginError(@"plugin: response is not valid UTF-8");
        }
        return nil;
    }
    return text;
}

- (void)stop {
    void *handle = _handle;
    _handle = NULL;
    _active = NO;
    if (handle != NULL) {
        px_plugin_process_stop(handle);
        px_plugin_process_free(handle);
    }
}

@end
