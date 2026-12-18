#import "PraxoKelivela.h"

#import "PraxoJSON.h"

static NSString *PXRKelivelaString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static void PXRKelivelaSetError(NSError **error, NSString *code, NSString *message) {
    if (error != NULL) {
        *error = PXRCoreError(code, message);
    }
}

static NSString *PXRKelivelaTrimSlashes(NSString *text) {
    NSUInteger length = text.length;
    while (length > 0 && [text characterAtIndex:length - 1] == '/') {
        length--;
    }
    return [text substringToIndex:length];
}

static NSString *PXRKelivelaEncode(NSString *text) {
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    return [text stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: text;
}

static NSString *PXRKelivelaKey(void) {
    return [[NSUUID UUID] UUIDString];
}

static NSString *PXRKelivelaErrorCode(NSString *code) {
    if (code.length == 0) return @"KELIVELA_HTTP";
    if ([code isEqualToString:@"NOT_FOUND"]) return @"KELIVELA_NOT_FOUND";
    if ([code isEqualToString:@"PERMISSION_DENIED"]) {
        return @"KELIVELA_PERMISSION_DENIED";
    }
    if ([code isEqualToString:@"DEADLINE_EXCEEDED"]) {
        return @"KELIVELA_DEADLINE_EXCEEDED";
    }
    if ([code isEqualToString:@"CONFLICT"]) return @"KELIVELA_CONFLICT";
    if ([code isEqualToString:@"UNAUTHENTICATED"]) {
        return @"KELIVELA_UNAUTHENTICATED";
    }
    if ([code isEqualToString:@"INVALID_ARGUMENT"]) {
        return @"KELIVELA_INVALID_ARGUMENT";
    }
    return @"KELIVELA_ERROR";
}

static BOOL PXRKelivelaValidate(NSDictionary<NSString *, id> *config,
                                NSError **error) {
    NSString *endpoint = PXRKelivelaString(config[@"endpoint"]);
    NSURL *url = [NSURL URLWithString:endpoint];
    if (url == nil || url.scheme.length == 0 || url.host.length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: endpoint is invalid");
        return NO;
    }
    if (![url.scheme isEqualToString:@"https"] &&
        ![url.scheme isEqualToString:@"http"]) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: endpoint must use https or loopback http");
        return NO;
    }
    if ([url.scheme isEqualToString:@"http"]) {
        NSString *host = url.host;
        BOOL loopback = [host isEqualToString:@"localhost"] ||
                        [host isEqualToString:@"::1"] ||
                        [host isEqualToString:@"[::1]"];
        if (!loopback && PXRStringHasPrefix(host, @"127.")) {
            loopback = YES;
            for (NSUInteger index = 0; index < host.length; index++) {
                unichar character = [host characterAtIndex:index];
                if (!((character >= '0' && character <= '9') ||
                      character == '.')) {
                    loopback = NO;
                }
            }
        }
        if (!loopback) {
            PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                                @"kelivela: plain http is limited to loopback");
            return NO;
        }
    }
    if (url.user.length > 0 || url.password.length > 0 ||
        url.query.length > 0 || url.fragment.length > 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: endpoint must not contain credentials, query, or fragment");
        return NO;
    }
    if (PXRKelivelaString(config[@"token"]).length == 0 ||
        PXRKelivelaString(config[@"templateId"]).length == 0 ||
        PXRKelivelaString(config[@"templateVersion"]).length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: token, template id and version are required");
        return NO;
    }
    NSInteger ttl = [config[@"ttlSeconds"] isKindOfClass:[NSNumber class]]
        ? [config[@"ttlSeconds"] integerValue] : 0;
    if (ttl <= 0 || ttl > 86400) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: ttl must be within (0, 86400]");
        return NO;
    }
    NSString *cleanup = PXRKelivelaString(config[@"cleanup"]);
    if (![cleanup isEqualToString:@"destroy"] &&
        ![cleanup isEqualToString:@"detach"]) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: cleanup must be destroy or detach");
        return NO;
    }
    NSArray *capabilities = config[@"capabilities"];
    if (![capabilities isKindOfClass:[NSArray class]] ||
        capabilities.count == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_CONFIG",
                            @"kelivela: at least one capability is required");
        return NO;
    }
    return YES;
}

static NSDictionary<NSString *, id> * _Nullable PXRKelivelaRequest(
    NSDictionary<NSString *, id> *config,
    NSString *method,
    NSString *path,
    NSDictionary<NSString *, NSString *> * _Nullable query,
    id _Nullable body,
    NSString *key,
    NSError **error) {
    PXRKelivelaTransport transport = config[@"transport"];
    if (transport == nil) {
        PXRKelivelaSetError(error, @"KELIVELA_HTTP",
                            @"kelivela: inject a transport; no HTTP client is bundled");
        return nil;
    }
    NSMutableString *url = [NSMutableString stringWithFormat:@"%@/sandbox/v1%@",
        PXRKelivelaTrimSlashes(PXRKelivelaString(config[@"endpoint"])), path];
    if (query.count > 0) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *name in query) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@",
                PXRKelivelaEncode(name), PXRKelivelaEncode(query[name])]];
        }
        [url appendFormat:@"?%@", [parts componentsJoinedByString:@"&"]];
    }
    NSMutableDictionary<NSString *, id> *headers = [NSMutableDictionary dictionary];
    headers[@"Authorization"] = [@"Bearer " stringByAppendingString:
        PXRKelivelaString(config[@"token"])];
    if (key.length > 0) {
        headers[@"Idempotency-Key"] = key;
    }
    NSData *payload = nil;
    if (body != nil) {
        NSError *encodeError = nil;
        NSString *text = PXRJSONText(body, &encodeError);
        if (text == nil) {
            if (error != NULL) *error = encodeError;
            return nil;
        }
        payload = [text dataUsingEncoding:NSUTF8StringEncoding];
        headers[@"Content-Type"] = @"application/json";
    }
    NSError *transportError = nil;
    NSDictionary<NSString *, id> *response = transport(method, url, headers,
                                                       payload, &transportError);
    if (response == nil) {
        if (error != NULL) {
            *error = transportError ?: PXRCoreError(@"KELIVELA_HTTP",
                                                    @"kelivela: request failed");
        }
        return nil;
    }
    NSInteger status = [response[@"status"] isKindOfClass:[NSNumber class]]
        ? [response[@"status"] integerValue] : 0;
    NSString *text = PXRKelivelaString(response[@"body"]);
    if (status < 200 || status >= 300) {
        NSString *code = @"";
        NSString *message = @"";
        id value = nil;
        NSError *ignored = nil;
        if (PXRParseJSONText(text, &value, &ignored) &&
            [value isKindOfClass:[NSDictionary class]]) {
            id failure = value[@"error"];
            if ([failure isKindOfClass:[NSDictionary class]]) {
                code = PXRKelivelaString(failure[@"code"]);
                message = PXRKelivelaString(failure[@"message"]);
            }
        }
        NSString *detail = code.length == 0
            ? [NSString stringWithFormat:@"kelivela: HTTP %ld", (long)status]
            : [NSString stringWithFormat:@"kelivela: %@: %@", code,
               message.length == 0 ? @"request failed" : message];
        PXRKelivelaSetError(error, PXRKelivelaErrorCode(code), detail);
        return nil;
    }
    NSString *trimmed = [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return @{};
    id value = nil;
    NSError *parseError = nil;
    if (!PXRParseJSONText(text, &value, &parseError) ||
        ![value isKindOfClass:[NSDictionary class]]) {
        if (error != NULL) {
            *error = parseError ?: PXRCoreError(@"KELIVELA_RESPONSE",
                                                @"kelivela: invalid response");
        }
        return nil;
    }
    return value;
}

static NSDictionary<NSString *, id> * _Nullable PXRKelivelaWaitSandbox(
    NSDictionary<NSString *, id> *config,
    NSString *sandboxId,
    NSTimeInterval timeout,
    BOOL closed,
    NSError **error) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (YES) {
        NSDictionary *value = PXRKelivelaRequest(
            config, @"GET", [@"/sandboxes/" stringByAppendingString:
                PXRKelivelaEncode(sandboxId)], nil, nil, @"", error);
        if (value == nil) return nil;
        NSString *state = PXRKelivelaString(value[@"state"]);
        BOOL terminal = closed
            ? ([state isEqualToString:@"closed"] ||
               [state isEqualToString:@"failed"] ||
               [state isEqualToString:@"cleanup_unknown"])
            : ([state isEqualToString:@"ready"] ||
               [state isEqualToString:@"closed"] ||
               [state isEqualToString:@"failed"] ||
               [state isEqualToString:@"cleanup_unknown"]);
        if (terminal) return value;
        if ([deadline timeIntervalSinceNow] <= 0) {
            PXRKelivelaSetError(error, @"KELIVELA_TIMEOUT",
                                @"kelivela: timed out waiting for sandbox");
            return nil;
        }
        [NSThread sleepForTimeInterval:0.05];
    }
}

static NSDictionary<NSString *, id> * _Nullable PXRKelivelaWaitOperation(
    NSDictionary<NSString *, id> *config,
    NSString *operationId,
    NSTimeInterval timeout,
    NSError **error) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (YES) {
        NSDictionary *value = PXRKelivelaRequest(
            config, @"GET", [@"/operations/" stringByAppendingString:
                PXRKelivelaEncode(operationId)], nil, nil, @"", error);
        if (value == nil) return nil;
        NSString *state = PXRKelivelaString(value[@"state"]);
        if ([state isEqualToString:@"succeeded"] ||
            [state isEqualToString:@"failed"] ||
            [state isEqualToString:@"canceled"] ||
            [state isEqualToString:@"outcome_unknown"]) {
            return value;
        }
        if ([deadline timeIntervalSinceNow] <= 0) {
            PXRKelivelaSetError(error, @"KELIVELA_TIMEOUT",
                                @"kelivela: timed out waiting for operation");
            return nil;
        }
        [NSThread sleepForTimeInterval:0.05];
    }
}

NSMutableDictionary<NSString *, id> *PXRKelivelaConfigCreate(
    NSString *endpoint,
    NSString *token,
    NSString *templateId,
    NSString *templateVersion) {
    return [@{
        @"endpoint": endpoint ?: @"",
        @"token": token ?: @"",
        @"templateId": templateId ?: @"",
        @"templateVersion": templateVersion ?: @"",
        @"ttlSeconds": @60,
        @"capabilities": @[@"files.read", @"files.write", @"commands.execute"],
        @"network": @"deny",
        @"isolation": @"none",
        @"cleanup": @"destroy",
    } mutableCopy];
}

NSDictionary<NSString *, id> * _Nullable PXRKelivelaOpen(
    NSDictionary<NSString *, id> *config,
    NSString *idempotencyKey,
    NSError **error) {
    if (error != NULL) *error = nil;
    if (!PXRKelivelaValidate(config, error)) return nil;
    if (idempotencyKey.length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                            @"kelivela: idempotency key is required");
        return nil;
    }
    NSMutableDictionary<NSString *, id> *body = [NSMutableDictionary dictionary];
    body[@"templateId"] = PXRKelivelaString(config[@"templateId"]);
    body[@"templateVersion"] = PXRKelivelaString(config[@"templateVersion"]);
    body[@"ttlSeconds"] = config[@"ttlSeconds"] ?: @60;
    body[@"capabilities"] = config[@"capabilities"] ?: @[];
    body[@"requirements"] = @{
        @"network": PXRKelivelaString(config[@"network"]),
        @"isolation": PXRKelivelaString(config[@"isolation"]),
    };
    NSDictionary *created = PXRKelivelaRequest(config, @"POST", @"/sandboxes",
                                               nil, body, idempotencyKey, error);
    if (created == nil) return nil;
    NSString *sandboxId = PXRKelivelaString(created[@"id"]);
    if (sandboxId.length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_RESPONSE",
                            @"kelivela: create response has no sandbox id");
        return nil;
    }
    NSDictionary *sandbox = PXRKelivelaWaitSandbox(config, sandboxId, 30, NO,
                                                   error);
    if (sandbox == nil) return nil;
    if (![PXRKelivelaString(sandbox[@"state"]) isEqualToString:@"ready"]) {
        PXRKelivelaSetError(error, @"KELIVELA_UNAVAILABLE",
                            @"kelivela: sandbox is not ready");
        return nil;
    }
    return @{@"config": config, @"id": sandboxId, @"sandbox": sandbox};
}

NSDictionary<NSString *, id> * _Nullable PXRKelivelaAttach(
    NSDictionary<NSString *, id> *config,
    NSString *sandboxId,
    NSError **error) {
    if (error != NULL) *error = nil;
    if (!PXRKelivelaValidate(config, error)) return nil;
    if (sandboxId.length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                            @"kelivela: sandbox id is required");
        return nil;
    }
    NSDictionary *sandbox = PXRKelivelaRequest(
        config, @"POST", [NSString stringWithFormat:@"/sandboxes/%@/attach",
        PXRKelivelaEncode(sandboxId)], nil, nil, @"", error);
    if (sandbox == nil) return nil;
    NSString *identifier = PXRKelivelaString(sandbox[@"id"]);
    return @{@"config": config,
             @"id": identifier.length > 0 ? identifier : sandboxId,
             @"sandbox": sandbox};
}

NSString * _Nullable PXRKelivelaRead(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    NSError **error) {
    if (error != NULL) *error = nil;
    NSDictionary *config = session[@"config"] ?: @{};
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSDictionary *value = PXRKelivelaRequest(
        config, @"GET",
        [NSString stringWithFormat:@"/sandboxes/%@/files",
         PXRKelivelaEncode(sandboxId)],
        @{@"path": path ?: @""}, nil, @"", error);
    if (value == nil) return nil;
    NSString *encoded = PXRKelivelaString(value[@"contentBase64"]);
    if (![value[@"contentBase64"] isKindOfClass:[NSString class]]) {
        PXRKelivelaSetError(error, @"KELIVELA_RESPONSE",
                            @"kelivela: read response has no content");
        return nil;
    }
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (data == nil) {
        PXRKelivelaSetError(error, @"KELIVELA_RESPONSE",
                            @"kelivela: invalid base64 content");
        return nil;
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

NSDictionary<NSString *, id> * _Nullable PXRKelivelaWrite(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    NSString *content,
    NSError **error) {
    if (error != NULL) *error = nil;
    NSDictionary *config = session[@"config"] ?: @{};
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSData *data = [(content ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *body = @{
        @"contentBase64": [data base64EncodedStringWithOptions:0],
    };
    return PXRKelivelaRequest(
        config, @"PUT",
        [NSString stringWithFormat:@"/sandboxes/%@/files",
         PXRKelivelaEncode(sandboxId)],
        @{@"path": path ?: @""}, body, @"", error);
}

NSArray<NSDictionary<NSString *, id> *> * _Nullable PXRKelivelaList(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    NSError **error) {
    if (error != NULL) *error = nil;
    NSDictionary *config = session[@"config"] ?: @{};
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSDictionary *value = PXRKelivelaRequest(
        config, @"GET",
        [NSString stringWithFormat:@"/sandboxes/%@/entries",
         PXRKelivelaEncode(sandboxId)],
        @{@"path": path ?: @""}, nil, @"", error);
    if (value == nil) return nil;
    id entries = value[@"entries"];
    return [entries isKindOfClass:[NSArray class]] ? entries : @[];
}

BOOL PXRKelivelaDelete(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    BOOL recursive,
    NSError **error) {
    if (error != NULL) *error = nil;
    NSDictionary *config = session[@"config"] ?: @{};
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSMutableDictionary *query = [@{@"path": path ?: @""} mutableCopy];
    if (recursive) query[@"recursive"] = @"true";
    NSDictionary *value = PXRKelivelaRequest(
        config, @"DELETE",
        [NSString stringWithFormat:@"/sandboxes/%@/files",
         PXRKelivelaEncode(sandboxId)], query, nil, @"", error);
    return value != nil;
}

NSDictionary<NSString *, id> * _Nullable PXRKelivelaExecute(
    NSDictionary<NSString *, id> *session,
    NSArray<NSString *> *argv,
    NSString * _Nullable cwd,
    NSInteger timeoutMs,
    NSError **error) {
    if (error != NULL) *error = nil;
    if (argv.count == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                            @"kelivela: argv is required");
        return nil;
    }
    NSDictionary *config = session[@"config"] ?: @{};
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSMutableDictionary *body = [@{
        @"kind": @"command",
        @"argv": argv,
        @"timeoutMs": @(timeoutMs),
    } mutableCopy];
    if (cwd.length > 0) body[@"dir"] = cwd;
    NSDictionary *operation = PXRKelivelaRequest(
        config, @"POST",
        [NSString stringWithFormat:@"/sandboxes/%@/operations",
         PXRKelivelaEncode(sandboxId)], nil, body, PXRKelivelaKey(), error);
    if (operation == nil) return nil;
    NSString *operationId = PXRKelivelaString(operation[@"id"]);
    if (operationId.length == 0) {
        PXRKelivelaSetError(error, @"KELIVELA_RESPONSE",
                            @"kelivela: submit response has no operation id");
        return nil;
    }
    NSDictionary *finished = PXRKelivelaWaitOperation(
        config, operationId, (timeoutMs + 5000) / 1000.0, error);
    if (finished == nil) return nil;
    if (![PXRKelivelaString(finished[@"state"]) isEqualToString:@"succeeded"]) {
        NSString *code = PXRKelivelaString(finished[@"error"][@"code"]);
        NSString *suffix = code.length > 0
            ? [NSString stringWithFormat:@" (%@)", code] : @"";
        PXRKelivelaSetError(error, @"KELIVELA_OPERATION_FAILED",
                            [NSString stringWithFormat:@"kelivela: operation ended %@%@",
                             PXRKelivelaString(finished[@"state"]), suffix]);
        return nil;
    }
    return finished;
}

NSArray<NSDictionary<NSString *, id> *> *PXRKelivelaTools(
    NSDictionary<NSString *, id> *session) {
    NSDictionary *snapshot = [session copy];
    return @[
        PXRToolCreate(@"fs.read",
                      @"Read a UTF-8 file from the remote sandbox.",
                      ^id(NSDictionary<NSString *, id> *arguments, NSError **error) {
            NSString *path = PXRKelivelaString(arguments[@"path"]);
            if (path.length == 0) {
                PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                                    @"kelivela: path is required");
                return nil;
            }
            NSString *data = PXRKelivelaRead(snapshot, path, error);
            if (data == nil) return nil;
            return @{@"path": path, @"content": data, @"bytes": @(data.length)};
        }),
        PXRToolCreate(@"fs.write",
                      @"Write a UTF-8 file in the remote sandbox.",
                      ^id(NSDictionary<NSString *, id> *arguments, NSError **error) {
            NSString *path = PXRKelivelaString(arguments[@"path"]);
            NSString *content = PXRKelivelaString(arguments[@"content"]);
            if (path.length == 0) {
                PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                                    @"kelivela: path is required");
                return nil;
            }
            return PXRKelivelaWrite(snapshot, path, content, error);
        }),
        PXRToolCreate(@"fs.list",
                      @"List files in a remote sandbox directory.",
                      ^id(NSDictionary<NSString *, id> *arguments, NSError **error) {
            NSString *path = PXRKelivelaString(arguments[@"path"]);
            NSArray *entries = PXRKelivelaList(snapshot, path, error);
            if (entries == nil) return nil;
            return @{@"entries": entries};
        }),
        PXRToolCreate(@"fs.delete",
                      @"Delete a file or directory in the remote sandbox.",
                      ^id(NSDictionary<NSString *, id> *arguments, NSError **error) {
            NSString *path = PXRKelivelaString(arguments[@"path"]);
            if (path.length == 0) {
                PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                                    @"kelivela: path is required");
                return nil;
            }
            BOOL recursive = [arguments[@"recursive"] isKindOfClass:[NSNumber class]]
                ? [arguments[@"recursive"] boolValue] : NO;
            if (!PXRKelivelaDelete(snapshot, path, recursive, error)) return nil;
            return @{@"path": path, @"status": @"deleted"};
        }),
        PXRToolCreate(@"fs.execute",
                      @"Execute a command in the remote sandbox.",
                      ^id(NSDictionary<NSString *, id> *arguments, NSError **error) {
            id command = arguments[@"command"];
            if (![command isKindOfClass:[NSArray class]]) {
                command = arguments[@"argv"];
            }
            if (![command isKindOfClass:[NSArray class]]) {
                PXRKelivelaSetError(error, @"KELIVELA_INVALID_ARGUMENT",
                                    @"kelivela: command is required");
                return nil;
            }
            NSString *cwd = PXRKelivelaString(arguments[@"cwd"]);
            NSInteger timeout = [arguments[@"timeoutMs"] isKindOfClass:[NSNumber class]]
                ? [arguments[@"timeoutMs"] integerValue] : 30000;
            NSDictionary *operation = PXRKelivelaExecute(snapshot, command, cwd,
                                                         timeout, error);
            if (operation == nil) return nil;
            return @{
                @"exitCode": operation[@"exitCode"] ?: @0,
                @"stdout": operation[@"stdout"] ?: @"",
                @"stderr": operation[@"stderr"] ?: @"",
            };
        }),
    ];
}

NSDictionary<NSString *, id> * _Nullable PXRKelivelaClose(
    NSDictionary<NSString *, id> *session,
    NSError **error) {
    if (error != NULL) *error = nil;
    NSDictionary *config = session[@"config"] ?: @{};
    if ([PXRKelivelaString(config[@"cleanup"]) isEqualToString:@"detach"]) {
        return session[@"sandbox"];
    }
    NSString *sandboxId = PXRKelivelaString(session[@"id"]);
    NSDictionary *value = PXRKelivelaRequest(
        config, @"POST",
        [NSString stringWithFormat:@"/sandboxes/%@/close",
         PXRKelivelaEncode(sandboxId)], nil, nil, PXRKelivelaKey(), error);
    if (value == nil) return nil;
    return PXRKelivelaWaitSandbox(config, sandboxId, 30, YES, error);
}
