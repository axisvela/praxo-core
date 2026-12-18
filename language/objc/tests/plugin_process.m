#import <Foundation/Foundation.h>

#import "PraxoPluginProcess.h"

static PXRPluginProcess *PXRTestPluginHost(NSString *python,
                                           NSString *argument) {
    PXRPluginProcessConfig *config =
        [[PXRPluginProcessConfig alloc] initWithPluginId:@"com.example.echo"
                                                   path:python];
    config.argument = argument;
    return [[PXRPluginProcess alloc] initWithConfig:config];
}

void runPluginProcessTests(void (*check)(BOOL, NSString *)) {
    const char *configured = getenv("PRAXO_PYTHON");
    NSString *python = configured != NULL
        ? [NSString stringWithUTF8String:configured]
#ifdef _WIN32
        : @"python";
#else
        : @"python3";
#endif
    PXRPluginProcessConfig *config =
        [[PXRPluginProcessConfig alloc] initWithPluginId:@"com.example.echo"
                                                   path:python];
    config.argument = @"tests/fixtures/process_plugin.py";
    PXRPluginProcess *host = [[PXRPluginProcess alloc] initWithConfig:config];
    NSError *error = nil;
    if (![host start:&error]) {
        check(NO, [@"plugin process start: " stringByAppendingString:error.localizedDescription]);
        return;
    }
    NSString *response = [host invoke:@"tool.provider"
                               method:@"echo"
                              payload:@"{\"text\":\"hi\"}"
                                error:&error];
    check([response isEqualToString:@"{\"text\":\"hi\"}"],
          @"plugin process echo response");
    error = nil;
    response = [host invoke:@"tool.provider"
                      method:@"denied"
                     payload:@""
                       error:&error];
    check(response == nil && error != nil && host.isActive,
          @"plugin process capability denial stays active");
    [host stop];
    check(!host.isActive, @"plugin process stopped");
    [host stop];
    check(!host.isActive, @"plugin process repeated stop");

    PXRPluginProcess *failed = PXRTestPluginHost(
        @"praxo-plugin-executable-that-does-not-exist",
        @"tests/fixtures/process_plugin.py");
    error = nil;
    check(![failed start:&error] && error != nil && !failed.isActive,
          @"plugin process start failure");
    [failed stop];
    check(!failed.isActive, @"plugin process failed stop is safe");

    PXRPluginProcessConfig *slowConfig =
        [[PXRPluginProcessConfig alloc] initWithPluginId:@"com.example.slow"
                                                   path:python];
    slowConfig.argument = @"tests/fixtures/slow_plugin.py";
    slowConfig.startTimeout = 0.2;
    slowConfig.invokeTimeout = 5.0;
    PXRPluginProcess *slow =
        [[PXRPluginProcess alloc] initWithConfig:slowConfig];
    NSTimeInterval started = [NSDate timeIntervalSinceReferenceDate];
    error = nil;
    BOOL startedSlow = [slow start:&error];
    NSTimeInterval elapsed =
        [NSDate timeIntervalSinceReferenceDate] - started;
    check(!startedSlow && error != nil && !slow.isActive,
          @"plugin process start timeout honored");
    check(elapsed < 5.0, @"plugin process start timeout bounded");
    [slow stop];

    PXRPluginProcessConfig *timeoutConfig =
        [[PXRPluginProcessConfig alloc] initWithPluginId:@"com.example.echo"
                                                   path:python];
    timeoutConfig.argument = @"tests/fixtures/process_plugin.py";
    timeoutConfig.invokeTimeout = 0.2;
    PXRPluginProcess *timed = [[PXRPluginProcess alloc] initWithConfig:timeoutConfig];
    error = nil;
    check([timed start:&error], @"plugin process timeout host start");
    started = [NSDate timeIntervalSinceReferenceDate];
    response = [timed invoke:@"tool.provider"
                      method:@"block"
                     payload:@""
                       error:&error];
    elapsed = [NSDate timeIntervalSinceReferenceDate] - started;
    check(response == nil && error != nil,
          @"plugin process invoke timeout fails");
    check(elapsed < 5.0, @"plugin process invoke timeout bounded");
    check(!timed.isActive,
          @"plugin process active state synced after timeout");
    [timed stop];
    [timed stop];

    timeoutConfig.invokeTimeout = 2.0;
    error = nil;
    check([timed start:&error], @"plugin process restart after timeout");
    response = [timed invoke:@"tool.provider"
                       method:@"echo"
                      payload:@"restart"
                        error:&error];
    check([response isEqualToString:@"restart"],
          @"plugin process restart echo");
    [timed stop];

    __weak PXRPluginProcess *weakHost = nil;
    @autoreleasepool {
        PXRPluginProcess *released = [[PXRPluginProcess alloc]
            initWithConfig:config];
        weakHost = released;
        error = nil;
        check([released start:&error], @"plugin process dealloc host start");
        response = [released invoke:@"tool.provider"
                              method:@"echo"
                             payload:@"dealloc"
                               error:&error];
        check([response isEqualToString:@"dealloc"],
              @"plugin process dealloc host echo");
    }
    check(weakHost == nil, @"plugin process dealloc releases handle");
}
