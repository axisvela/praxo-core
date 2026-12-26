#import <Foundation/Foundation.h>

#include <stdlib.h>

extern void runSpec04Tests(NSString *specRoot, void (*check)(BOOL, NSString *));

static NSUInteger localFailures = 0;

static void localCheck(BOOL condition, NSString *message) {
    if (!condition) {
        localFailures++;
        fprintf(stderr, "SPEC04 FAIL %s\n", message.UTF8String ?: "");
    }
}

#if defined(_WIN32)
__declspec(dllexport)
#endif
int praxo_objc_spec04_run(const char *specRoot) {
    @autoreleasepool {
        localFailures = 0;
        NSString *root = specRoot != NULL && specRoot[0] != '\0'
            ? [NSString stringWithUTF8String:specRoot]
            : [NSString stringWithUTF8String:getenv("PRAXO_SPEC_ROOT") ?: "spec"];
        runSpec04Tests(root ?: @"spec", localCheck);
        return localFailures == 0 ? 0 : 1;
    }
}
