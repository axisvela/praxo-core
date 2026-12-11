#import <Foundation/Foundation.h>

#import "PraxoPortableConfig.h"

static BOOL Rejects(NSString *text, PXRExtensionKnown known, NSString *code) {
    NSError *error = nil;
    BOOL accepted = PXRPortableConfigValidate(text, known, &error);
    return !accepted
        && [error.userInfo[NSLocalizedDescriptionKey] isEqualToString:code];
}

void runPortableConfigTests(void (*check)(BOOL, NSString *)) {
    NSString *valid = @"{\"localId\":\"agent:demo\",\"core_config_version\":\"1.0\","
        "\"app\":{\"name\":\"Demo\",\"description\":\"demo\"},"
        "\"model\":{\"id\":\"openai:gpt-5\"},"
        "\"observability\":{\"log_level\":\"info\"},"
        "\"profile\":{\"mode\":\"react\",\"effort\":\"medium\"},"
        "\"tools\":[{\"name\":\"catalog.lookup\",\"description\":\"lookup\"}]}";
    NSError *error = nil;
    PXRPortableConfig *config = PXRPortableConfigLoad(valid, nil, &error);
    check(config != nil && error == nil, @"portable valid config loads");
    check([config.modelId isEqualToString:@"openai:gpt-5"],
          @"portable model binding");
    check([config.logLevel isEqualToString:@"info"], @"portable log level");
    check([config.profileMode isEqualToString:@"react"], @"portable profile");
    check([config allowsTool:@"catalog.lookup"]
              && ![config allowsTool:@"catalog.delete"],
          @"portable tool scope");

    NSString *validExtension = @"{\"localId\":\"agent:demo\","
        "\"core_config_version\":\"1.0\",\"app\":{\"name\":\"Demo\"},"
        "\"model\":{\"id\":\"openai:gpt-5\"},"
        "\"extensions\":[{\"id\":\"acme.demo.v1\",\"config\":{\"x\":1}}]}";
    PXRExtensionKnown known = ^BOOL(NSString *identifier) {
        return [identifier isEqualToString:@"acme.demo.v1"];
    };
    check(PXRPortableConfigValidate(validExtension, known, &error),
          @"known extension accepted");

    check(Rejects(@"{\"localId\":\"a\"}x", nil, @"INVALID_JSON"),
          @"trailing data rejected");
    check(Rejects(@"{\"localId\":\"a\",\"localId\":\"b\","
                  "\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},"
                  "\"model\":{\"id\":\"m\"}}",
                  nil, @"INVALID_JSON"),
          @"duplicate key rejected");
    check(Rejects(@"{\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},"
                  "\"model\":{\"id\":\"m\"}}",
                  nil, @"INVALID_SCHEMA"),
          @"missing localId rejected");
    check(Rejects(@"{\"localId\":\"a\",\"core_config_version\":\"1.0\","
                  "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
                  "\"tools\":[{\"name\":\"bad/name\"}]}",
                  nil, @"INVALID_SCHEMA"),
          @"invalid tool name rejected");
    check(Rejects(@"{\"localId\":\"a\",\"core_config_version\":\"1.0\","
                  "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
                  "\"tools\":[{\"name\":\"t\"},{\"name\":\"t\"}]}",
                  nil, @"INVALID_SCHEMA"),
          @"duplicate tool rejected");
    check(Rejects(@"{\"localId\":\"a\",\"core_config_version\":\"1.0\","
                  "\"app\":{\"name\":\"a\"},\"model\":{\"id\":\"m\"}}",
                  nil, @"INVALID_SEMANTICS"),
          @"app name equal to localId rejected");
    check(Rejects(validExtension, ^BOOL(NSString *identifier) {
                      (void)identifier;
                      return NO;
                  }, @"INVALID_SEMANTICS"),
          @"unknown required extension rejected");
    check(Rejects(@"{\"localId\":\"a\",\"core_config_version\":\"1.0\","
                  "\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},"
                  "\"extensions\":[{\"id\":\"acme\"}]}",
                  known, @"INVALID_SCHEMA"),
          @"invalid extension id rejected");
}
