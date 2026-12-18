#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include "praxo_plugin_process.h"
#include "plugin_process_internal.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

#ifndef _WIN32
static int run_plugin_mode(void) {
    char line[8192];
    while (fgets(line, sizeof(line), stdin) != NULL) {
        char id[128] = "";
        char method[128] = "";
        const char *start = strstr(line, "\"id\":\"");
        if (start != NULL) {
            start += strlen("\"id\":\"");
            size_t index = 0;
            while (start[index] != '\0' && start[index] != '"' &&
                   index + 1 < sizeof(id)) {
                id[index] = start[index];
                index++;
            }
            id[index] = '\0';
        }
        start = strstr(line, "\"method\":\"");
        if (start != NULL) {
            start += strlen("\"method\":\"");
            size_t index = 0;
            while (start[index] != '\0' && start[index] != '"' &&
                   index + 1 < sizeof(method)) {
                method[index] = start[index];
                index++;
            }
            method[index] = '\0';
        }
        printf("{\"id\":\"%s\",\"version\":1,\"ok\":true,\"payload\":\"\"}\n",
            id);
        fflush(stdout);
        if (strcmp(method, "shutdown") == 0) break;
    }
    return 0;
}
#endif

#ifndef _WIN32
static int self_path(char *buffer, size_t size, const char *argv0) {
#ifdef _WIN32
    DWORD length = GetModuleFileNameA(NULL, buffer, (DWORD)size);
    return length > 0 && (size_t)length < size;
#else
    ssize_t length = readlink("/proc/self/exe", buffer, size - 1);
    if (length > 0) {
        buffer[length] = '\0';
        return 1;
    }
    if (argv0 != NULL && strlen(argv0) < size) {
        strcpy(buffer, argv0);
        return 1;
    }
    return 0;
#endif
}
#endif

static int response_equals(unsigned char *response, size_t length,
        const char *expected) {
    return response != NULL && length == strlen(expected) &&
        memcmp(response, expected, length) == 0;
}

static PxPluginProcessConfig valid_config(const char *python,
        const char *fixture) {
    static const char *args[1];
    args[0] = fixture;
    PxPluginProcessConfig config = {
        .plugin_id = "com.example.echo",
        .path = python,
        .args = args,
        .arg_count = 1,
        .token = NULL,
        .start_timeout_ms = 5000,
        .invoke_timeout_ms = 2000,
    };
    return config;
}

int main(int argc, char **argv) {
#ifndef _WIN32
    if (getenv("PRAXO_TEST_PLUGIN_SELF") != NULL) return run_plugin_mode();
    for (int index = 1; index < argc; index++)
        if (strcmp(argv[index], "--plugin-mode") == 0) return run_plugin_mode();
#endif
    const char *python = getenv("PYTHON");
    if (python == NULL || python[0] == '\0') python = "python";
    const char *fixture = "../tests/fixtures/process_plugin.py";
    FILE *probe = fopen(fixture, "rb");
    if (probe == NULL) {
        fixture = "language/c/tests/fixtures/process_plugin.py";
        probe = fopen(fixture, "rb");
    }
    if (probe != NULL) fclose(probe);
    PxPluginProcessConfig config = valid_config(python, fixture);
    const char *error = NULL;
    PxPluginProcess *host = px_plugin_process_start(&config, &error);
    if (host == NULL) fprintf(stderr, "start error: %s\n", error == NULL ? "null" : error);
    assert(host != NULL);
    unsigned char *response = NULL;
    size_t response_length = 0;
    const char *payload = "{\"text\":\"hi\"}";
    int ok = px_plugin_process_invoke(host, "tool.provider", "echo",
        (const unsigned char *)payload, strlen(payload), &response,
        &response_length, &error);
    assert(ok);
    assert(response_length == strlen(payload));
    assert(memcmp(response, payload, response_length) == 0);
    free(response);
    response = NULL;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "env",
        (const unsigned char *)"PATH", 4, &response, &response_length, &error);
    assert(ok && response_length == 0);
    free(response);
    response = NULL;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "env",
        (const unsigned char *)"PRAXOVELA_PLUGIN_TOKEN", strlen("PRAXOVELA_PLUGIN_TOKEN"), &response,
        &response_length, &error);
    assert(ok && response_length > 0);
    free(response);
    response = NULL;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "denied", NULL, 0,
        &response, &response_length, &error);
    assert(!ok && error != NULL && strcmp(error, "CAPABILITY_DENIED") == 0);
    ok = px_plugin_process_invoke(host, "tool.provider", "echo",
        (const unsigned char *)payload, strlen(payload), &response,
        &response_length, &error);
    assert(ok && response_length == strlen(payload));
    free(response);
    response = NULL;
    error = NULL;
    size_t huge_len = 300000;
    char *huge = malloc(huge_len + 1);
    assert(huge != NULL);
    memset(huge, 'a', huge_len);
    huge[huge_len] = '\0';
    ok = px_plugin_process_invoke(host, huge, "echo", NULL, 0, &response,
        &response_length, &error);
    assert(!ok && error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    free(huge);
    response = NULL;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "echo",
        (const unsigned char *)payload, strlen(payload), &response,
        &response_length, &error);
    assert(ok && response_length == strlen(payload));
    free(response);
    px_plugin_process_stop(host);
    px_plugin_process_stop(host);
    px_plugin_process_free(host);
    config.invoke_timeout_ms = 200;
    host = px_plugin_process_start(&config, &error);
    assert(host != NULL);
    response = NULL;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "block", NULL, 0,
        &response, &response_length, &error);
    assert(!ok && error != NULL && strcmp(error, "TIMEOUT") == 0);
    assert(px_plugin_process_is_active(host) == 0);
    ok = px_plugin_process_invoke(host, "tool.provider", "echo", NULL, 0,
        &response, &response_length, &error);
    assert(!ok && error != NULL && strcmp(error, "NOT_ACTIVE") == 0);
    px_plugin_process_free(host);

    host = px_plugin_process_start(&config, &error);
    assert(host != NULL);
    response = NULL;
    response_length = 0;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "stall", NULL, 0,
        &response, &response_length, &error);
    assert(ok);
    free(response);
    response = NULL;
    error = NULL;
    size_t blocked_len = 180000;
    unsigned char *blocked = malloc(blocked_len);
    assert(blocked != NULL);
    memset(blocked, 'a', blocked_len);
    time_t blocked_start = time(NULL);
    ok = px_plugin_process_invoke(host, "tool.provider", "echo", blocked,
        blocked_len, &response, &response_length, &error);
    long blocked_seconds = (long)(time(NULL) - blocked_start);
    free(blocked);
    assert(!ok && error != NULL && strcmp(error, "TIMEOUT") == 0);
    assert(blocked_seconds < 10);
    px_plugin_process_free(host);

    const char *exit_args[] = {"-c", "raise SystemExit(0)"};
    config = valid_config(python, fixture);
    config.args = exit_args;
    config.arg_count = 2;
    host = px_plugin_process_start(&config, &error);
    assert(host == NULL && error != NULL);
    config = valid_config(python, fixture);
    config.path = "praxo-plugin-executable-that-does-not-exist";
    host = px_plugin_process_start(&config, &error);
    assert(host == NULL && error != NULL);
    px_plugin_process_stop(NULL);
    px_plugin_process_free(NULL);

    const char *extra_args[] = {
        "C:\\normal\\path",
        "",
        "a b",
        "a\"b",
        "trailing\\",
        "two\\\\",
        "a\\\"b",
    };
    const char *argv_args[8];
    argv_args[0] = fixture;
    for (size_t index = 0; index < 7; index++)
        argv_args[index + 1] = extra_args[index];
    config = valid_config(python, fixture);
    config.args = argv_args;
    config.arg_count = 8;
    host = px_plugin_process_start(&config, &error);
    assert(host != NULL);
    response = NULL;
    response_length = 0;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "argv", NULL, 0,
        &response, &response_length, &error);
    assert(ok);
    assert(response_equals(response, response_length,
        "[\"C:\\\\normal\\\\path\",\"\",\"a b\",\"a\\\"b\","
        "\"trailing\\\\\",\"two\\\\\\\\\",\"a\\\\\\\"b\"]"));
    free(response);
    px_plugin_process_free(host);

    const char *slow_args[] = {fixture, "--slow-start"};
    config = valid_config(python, fixture);
    config.args = slow_args;
    config.arg_count = 2;
    config.start_timeout_ms = 200;
    time_t slow_start = time(NULL);
    error = NULL;
    host = px_plugin_process_start(&config, &error);
    long slow_seconds = (long)(time(NULL) - slow_start);
    assert(host == NULL && error != NULL && strcmp(error, "TIMEOUT") == 0);
    assert(slow_seconds < 10);

    config = valid_config(python, fixture);
    error = NULL;
    assert(px_plugin_process_start(NULL, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    PxPluginProcessConfig bad = config;
    bad.plugin_id = NULL;
    error = NULL;
    assert(px_plugin_process_start(&bad, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    bad = config;
    bad.path = NULL;
    error = NULL;
    assert(px_plugin_process_start(&bad, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    bad = config;
    bad.arg_count = -1;
    error = NULL;
    assert(px_plugin_process_start(&bad, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    bad = config;
    bad.args = NULL;
    bad.arg_count = 1;
    error = NULL;
    assert(px_plugin_process_start(&bad, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    const char *null_args[] = {NULL};
    bad = config;
    bad.args = null_args;
    bad.arg_count = 1;
    error = NULL;
    assert(px_plugin_process_start(&bad, &error) == NULL &&
        error != NULL && strcmp(error, "INVALID_REQUEST") == 0);

    config = valid_config(python, fixture);
    host = px_plugin_process_start(&config, &error);
    assert(host != NULL);
    response = NULL;
    response_length = 0;
    error = NULL;
    assert(px_plugin_process_invoke(host, "tool.provider", "echo", NULL, 0,
        NULL, &response_length, &error) == 0);
    assert(error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    error = NULL;
    assert(px_plugin_process_invoke(host, "tool.provider", "echo", NULL, 0,
        &response, NULL, &error) == 0);
    assert(error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    error = NULL;
    assert(px_plugin_process_invoke(host, NULL, "echo", NULL, 0,
        &response, &response_length, &error) == 0);
    assert(error != NULL && strcmp(error, "INVALID_REQUEST") == 0);
    char simple_response[64] = "x";
    char simple_error[128] = "";
    assert(px_plugin_process_invoke_simple(host, "tool.provider", "echo",
        payload, NULL, sizeof(simple_response), simple_error,
        sizeof(simple_error)) == 0);
    assert(strcmp(simple_error, "INVALID_REQUEST") == 0);
    simple_error[0] = '\0';
    assert(px_plugin_process_invoke_simple(host, "tool.provider", "echo",
        payload, simple_response, 0, simple_error, sizeof(simple_error)) == 0);
    assert(strcmp(simple_error, "INVALID_REQUEST") == 0);
    simple_error[0] = '\0';
    assert(px_plugin_process_invoke_simple(NULL, "tool.provider", "echo",
        payload, simple_response, sizeof(simple_response), simple_error,
        sizeof(simple_error)) == 0);
    assert(strcmp(simple_error, "NOT_ACTIVE") == 0);
    px_plugin_process_free(host);

#ifndef _WIN32
    char self[1024] = "";
    assert(self_path(self, sizeof(self), argc > 0 ? argv[0] : NULL));
    const char *self_args[] = {"--plugin-mode"};
    config = valid_config(python, fixture);
    config.path = self;
    config.args = self_args;
    config.arg_count = 1;
    error = NULL;
    host = px_plugin_process_start(&config, &error);
    assert(host != NULL);
    assert(px_plugin_process_is_active(host) == 1);
    response = NULL;
    response_length = 0;
    error = NULL;
    ok = px_plugin_process_invoke(host, "tool.provider", "health", NULL, 0,
        &response, &response_length, &error);
    assert(ok && response_length == 0);
    free(response);
    px_plugin_process_stop(host);
    px_plugin_process_free(host);
#endif

    void *simple_handle = NULL;
    simple_error[0] = '\0';
    assert(px_plugin_process_start_simple("com.example.echo", python, fixture,
        NULL, &simple_handle, simple_error, sizeof(simple_error)) == 1);
    assert(simple_handle != NULL);
    simple_response[0] = '\0';
    assert(px_plugin_process_invoke_simple(simple_handle, "tool.provider",
        "echo", payload, simple_response, sizeof(simple_response),
        simple_error, sizeof(simple_error)) == 1);
    assert(strcmp(simple_response, payload) == 0);
    px_plugin_process_stop_simple(simple_handle);
    simple_handle = NULL;
    simple_error[0] = '\0';
    assert(px_plugin_process_start_simple(NULL, python, fixture, NULL,
        &simple_handle, simple_error, sizeof(simple_error)) == 0);
    assert(simple_handle == NULL && strcmp(simple_error, "INVALID_REQUEST") == 0);
    simple_handle = (void *)1;
    simple_error[0] = '\0';
    assert(px_plugin_process_start_simple("com.example.echo", python,
        fixture, NULL, NULL, simple_error, sizeof(simple_error)) == 0);
    assert(strcmp(simple_error, "INVALID_REQUEST") == 0);

#ifdef _WIN32
    config = valid_config(python, fixture);
    for (int stage = 1; stage <= 3; stage++) {
        px_plugin_process_windows_set_fail_stage(stage);
        error = NULL;
        host = px_plugin_process_start(&config, &error);
        assert(host == NULL && error != NULL);
    }
    px_plugin_process_windows_set_fail_stage(0);
#endif

    printf("C plugin process tests passed\n");
    return 0;
}
