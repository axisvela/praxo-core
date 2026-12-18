#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include "praxo_plugin_process.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <string.h>

#include "praxo.h"
#include "plugin_process_internal.h"

#ifdef _WIN32
#include <windows.h>
#include <bcrypt.h>
#else
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

#define PX_PLUGIN_TOKEN_ENV "PRAXOVELA_PLUGIN_TOKEN"
#define PX_PLUGIN_FRAME_MAX 262144
#define PX_PLUGIN_B64 \
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

struct PxPluginProcess {
    char *plugin_id;
    char *token;
    char *buffer;
    size_t buffer_length;
    unsigned long long sequence;
    int active;
    int invoke_timeout_ms;
#ifdef _WIN32
    HANDLE process;
    HANDLE job;
    HANDLE input;
    HANDLE output;
#else
    int pid;
    int input;
    int output;
#endif
};

static _Thread_local char px_error_buffer[4096];

static void px_error(const char **error, const char *code) {
    if (error == NULL) return;
    if (code == NULL) {
        *error = NULL;
        return;
    }
    size_t length = strlen(code);
    if (length >= sizeof(px_error_buffer)) length = sizeof(px_error_buffer) - 1;
    if (length > 0) memcpy(px_error_buffer, code, length);
    px_error_buffer[length] = '\0';
    *error = px_error_buffer;
}

static char *px_copy(const char *value) {
    size_t length = value == NULL ? 0 : strlen(value);
    char *copy = malloc(length + 1);
    if (copy != NULL) {
        if (length > 0) memcpy(copy, value, length);
        copy[length] = '\0';
    }
    return copy;
}

static int px_fill_random(unsigned char *buffer, size_t length) {
#ifdef _WIN32
    return BCryptGenRandom(NULL, buffer, (ULONG)length,
        BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0 ? 0 : -1;
#else
    FILE *source = fopen("/dev/urandom", "rb");
    if (source == NULL) return -1;
    size_t total = 0;
    while (total < length) {
        size_t got = fread(buffer + total, 1, length - total, source);
        if (got == 0) {
            fclose(source);
            return -1;
        }
        total += got;
    }
    fclose(source);
    return 0;
#endif
}

static char *px_random_token(void) {
    unsigned char bytes[32];
    if (px_fill_random(bytes, sizeof(bytes)) != 0) return NULL;
    static const char digits[] = "0123456789abcdef";
    char *token = malloc(sizeof(bytes) * 2 + 1);
    if (token == NULL) return NULL;
    for (size_t index = 0; index < sizeof(bytes); index++) {
        token[index * 2] = digits[bytes[index] >> 4];
        token[index * 2 + 1] = digits[bytes[index] & 0x0f];
    }
    token[sizeof(bytes) * 2] = '\0';
    return token;
}

static char *px_b64_encode(const unsigned char *data, size_t length) {
    size_t output_length = ((length + 2) / 3) * 4 + 1;
    char *output = malloc(output_length);
    if (output == NULL) return NULL;
    size_t source = 0;
    size_t target = 0;
    while (source < length) {
        size_t remaining = length - source;
        unsigned int a = data[source];
        unsigned int b = remaining > 1 ? data[source + 1] : 0;
        unsigned int c = remaining > 2 ? data[source + 2] : 0;
        output[target++] = PX_PLUGIN_B64[a >> 2];
        output[target++] = PX_PLUGIN_B64[((a & 3) << 4) | (b >> 4)];
        output[target++] = remaining > 1
            ? PX_PLUGIN_B64[((b & 15) << 2) | (c >> 6)] : '=';
        output[target++] = remaining > 2 ? PX_PLUGIN_B64[c & 63] : '=';
        source += 3;
    }
    output[target] = '\0';
    return output;
}

static unsigned char *px_b64_decode(const char *text, size_t *length) {
    size_t input_length = strlen(text);
    unsigned char *output = malloc(input_length / 4 * 3 + 3);
    if (output == NULL) return NULL;
    unsigned int buffer = 0;
    int bits = 0;
    size_t count = 0;
    for (size_t index = 0; index < input_length; index++) {
        if (text[index] == '=') break;
        const char *position = strchr(PX_PLUGIN_B64, text[index]);
        if (position == NULL) {
            free(output);
            return NULL;
        }
        buffer = (buffer << 6) | (unsigned int)(position - PX_PLUGIN_B64);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            output[count++] = (unsigned char)((buffer >> bits) & 0xff);
        }
    }
    *length = count;
    return output;
}

#include "plugin_process_json.h"

#ifdef _WIN32

static char *px_environment(const char *token) {
    char *source = GetEnvironmentStringsA();
    if (source == NULL) return NULL;
    size_t total = 1;
    for (char *p = source; *p != '\0'; p += strlen(p) + 1) {
        if (strncmp(p, PX_PLUGIN_TOKEN_ENV "=",
                strlen(PX_PLUGIN_TOKEN_ENV) + 1) == 0)
            continue;
        total += strlen(p) + 1;
    }
    total += strlen(PX_PLUGIN_TOKEN_ENV) + strlen(token) + 2;
    char *block = malloc(total);
    if (block == NULL) {
        FreeEnvironmentStringsA(source);
        return NULL;
    }
    char *target = block;
    for (char *p = source; *p != '\0'; p += strlen(p) + 1) {
        if (strncmp(p, PX_PLUGIN_TOKEN_ENV "=",
                strlen(PX_PLUGIN_TOKEN_ENV) + 1) == 0)
            continue;
        size_t length = strlen(p) + 1;
        memcpy(target, p, length);
        target += length;
    }
    FreeEnvironmentStringsA(source);
    target += sprintf(target, "%s=%s", PX_PLUGIN_TOKEN_ENV, token) + 1;
    *target = '\0';
    return block;
}

static int px_test_fail_stage = 0;

void px_plugin_process_windows_set_fail_stage(int stage) {
    px_test_fail_stage = stage;
}

static int px_quote_append(char **cursor, const char *limit, char value) {
    if (*cursor >= limit) return 0;
    *(*cursor)++ = value;
    return 1;
}

static int px_quote_repeat(char **cursor, const char *limit, char value,
        size_t count) {
    for (size_t index = 0; index < count; index++) {
        if (!px_quote_append(cursor, limit, value)) return 0;
    }
    return 1;
}

static int px_quote(char **cursor, const char *limit, const char *value) {
    if (value == NULL) value = "";
    if (!px_quote_append(cursor, limit, '"')) return 0;
    const char *p = value;
    while (*p != '\0') {
        size_t backslashes = 0;
        while (*p == '\\') {
            backslashes++;
            p++;
        }
        if (*p == '"') {
            if (!px_quote_repeat(cursor, limit, '\\', backslashes * 2 + 1))
                return 0;
            if (!px_quote_append(cursor, limit, '"')) return 0;
            p++;
        } else if (*p == '\0') {
            if (!px_quote_repeat(cursor, limit, '\\', backslashes * 2))
                return 0;
            break;
        } else {
            if (!px_quote_repeat(cursor, limit, '\\', backslashes)) return 0;
            if (!px_quote_append(cursor, limit, *p)) return 0;
            p++;
        }
    }
    return px_quote_append(cursor, limit, '"');
}

static int px_read_line(PxPluginProcess *host, int timeout_ms,
    char *line, size_t capacity) {
    DWORD started = GetTickCount();
    for (;;) {
        char *newline = host->buffer_length == 0 ? NULL
            : memchr(host->buffer, '\n', host->buffer_length);
        if (newline != NULL) {
            size_t length = (size_t)(newline - host->buffer);
            if (length >= capacity) length = capacity - 1;
            memcpy(line, host->buffer, length);
            line[length] = '\0';
            size_t consumed = (size_t)(newline - host->buffer) + 1;
            memmove(host->buffer, host->buffer + consumed,
                host->buffer_length - consumed);
            host->buffer_length -= consumed;
            return 1;
        }
        DWORD available = 0;
        if (!PeekNamedPipe(host->output, NULL, 0, NULL, &available, NULL))
            return 0;
        if (available > 0) {
            if (host->buffer_length >= PX_PLUGIN_FRAME_MAX - 1) return 0;
            DWORD read = 0;
            DWORD space = (DWORD)(PX_PLUGIN_FRAME_MAX - 1 - host->buffer_length);
            if (available > space) available = space;
            if (!ReadFile(host->output, host->buffer + host->buffer_length,
                    available, &read, NULL))
                return 0;
            host->buffer_length += read;
            continue;
        }
        if ((DWORD)(GetTickCount() - started) >= (DWORD)timeout_ms) return -1;
        Sleep(2);
    }
}

static void px_terminate(PxPluginProcess *host) {
    if (host == NULL) return;
    host->active = 0;
    if (host->job != NULL) {
        TerminateJobObject(host->job, 1);
    }
    if (host->process != NULL) {
        WaitForSingleObject(host->process, 1000);
        TerminateProcess(host->process, 1);
        WaitForSingleObject(host->process, 1000);
        CloseHandle(host->process);
        host->process = NULL;
    }
    if (host->job != NULL) {
        CloseHandle(host->job);
        host->job = NULL;
    }
    if (host->input != NULL) {
        CloseHandle(host->input);
        host->input = NULL;
    }
    if (host->output != NULL) {
        CloseHandle(host->output);
        host->output = NULL;
    }
}

typedef struct {
    HANDLE input;
    const char *data;
    DWORD length;
    DWORD written;
    BOOL ok;
    HANDLE done;
} PxWriteJob;

static DWORD WINAPI px_write_job(LPVOID argument) {
    PxWriteJob *job = (PxWriteJob *)argument;
    job->ok = WriteFile(job->input, job->data, job->length, &job->written, NULL);
    SetEvent(job->done);
    return 0;
}

// px_write_bounded bounds a request write by the invocation deadline. It
// returns 1 on success, 0 on a write error, and -1 on timeout. On timeout the
// child is terminated so the blocked WriteFile fails, then the worker is joined
// before the caller's frame buffer leaves scope.
static int px_write_bounded(PxPluginProcess *host, const char *data,
        size_t length, int timeout_ms) {
    PxWriteJob job;
    job.input = host->input;
    job.data = data;
    job.length = (DWORD)length;
    job.written = 0;
    job.ok = FALSE;
    job.done = CreateEvent(NULL, TRUE, FALSE, NULL);
    if (job.done == NULL) return 0;
    HANDLE thread = CreateThread(NULL, 0, px_write_job, &job, 0, NULL);
    if (thread == NULL) { CloseHandle(job.done); return 0; }
    DWORD wait = WaitForSingleObject(job.done,
        timeout_ms > 0 ? (DWORD)timeout_ms : INFINITE);
    if (wait == WAIT_OBJECT_0) {
        int ok = (job.ok && job.written == job.length) ? 1 : 0;
        CloseHandle(thread);
        CloseHandle(job.done);
        return ok;
    }
    if (host->job != NULL) {
        TerminateJobObject(host->job, 1);
    } else if (host->process != NULL) {
        TerminateProcess(host->process, 1);
    }
    WaitForSingleObject(thread, INFINITE);
    CloseHandle(thread);
    CloseHandle(job.done);
    return -1;
}

#else
#include "plugin_process_posix.h"
#endif

// px_format appends a formatted fragment and fails (0) if it would truncate.
// snprintf returns the length it *would* have written, so adding that return
// value to the cursor without checking can advance the cursor past `end`; a
// later `end - cursor` then underflows to a huge size_t and writes out of
// bounds. Requiring written < space keeps the cursor inside the frame.
static int px_format(char **cursor, char *end, const char *format, ...) {
    if (*cursor >= end) return 0;
    size_t space = (size_t)(end - *cursor);
    va_list args;
    va_start(args, format);
    int written = vsnprintf(*cursor, space, format, args);
    va_end(args);
    if (written < 0 || (size_t)written >= space) return 0;
    *cursor += (size_t)written;
    return 1;
}

static int px_call(PxPluginProcess *host, const char *service,
    const char *method, const unsigned char *payload, size_t payload_length,
    unsigned char **response, size_t *response_length, const char **error,
    int timeout_ms) {
    *response = NULL;
    *response_length = 0;
    host->sequence++;
    char expected_id[48];
    snprintf(expected_id, sizeof(expected_id), "req-%llu", host->sequence);
    char *encoded = px_b64_encode(payload, payload_length);
    if (encoded == NULL) {
        px_error(error, "INTERNAL");
        return 0;
    }
    char frame[PX_PLUGIN_FRAME_MAX];
    char *cursor = frame;
    char *end = frame + sizeof(frame) - 2;
    if (!px_format(&cursor, end,
            "{\"id\":\"req-%llu\",\"version\":1,\"plugin_id\":\"", host->sequence))
        goto invalid;
    if (!px_escape(&cursor, end, host->plugin_id)) goto invalid;
    if (!px_format(&cursor, end, "\",\"service\":\"")) goto invalid;
    if (!px_escape(&cursor, end, service)) goto invalid;
    if (!px_format(&cursor, end, "\",\"method\":\"")) goto invalid;
    if (!px_escape(&cursor, end, method)) goto invalid;
    if (!px_format(&cursor, end, "\",\"token\":\"")) goto invalid;
    if (!px_escape(&cursor, end, host->token)) goto invalid;
    if (!px_format(&cursor, end, "\",\"payload\":\"%s\"}\n", encoded))
        goto invalid;
    free(encoded);
#ifdef _WIN32
    int write_result = px_write_bounded(host, frame, strlen(frame), timeout_ms);
    if (write_result < 0) {
        px_terminate(host);
        px_error(error, "TIMEOUT");
        return 0;
    }
    if (write_result == 0) {
        px_error(error, "INTERNAL");
        return 0;
    }
#else
    int write_result = px_write_frame(host, frame, strlen(frame), timeout_ms);
    if (write_result < 0) {
        px_terminate(host);
        px_error(error, "TIMEOUT");
        return 0;
    }
    if (write_result == 0) {
        px_terminate(host);
        px_error(error, "INTERNAL");
        return 0;
    }
#endif
    char line[PX_PLUGIN_FRAME_MAX];
    int read = px_read_line(host, timeout_ms, line, sizeof(line));
    if (read == 0) {
        px_terminate(host);
        px_error(error, "INTERNAL");
        return 0;
    }
    if (read < 0) {
        px_terminate(host);
        px_error(error, "TIMEOUT");
        return 0;
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *root = px_parse(&arena, line);
    int ok = 0;
    if (root != NULL && root->type == PX_OBJ) {
        const char *response_id = px_get_str(root, "id");
        if (response_id == NULL || strcmp(response_id, expected_id) != 0) {
            // A stale or unsolicited frame must not be attributed to this call.
            px_error(error, "INTERNAL");
        } else {
            PxValue *ok_value = px_obj_get(root, "ok");
            if (ok_value != NULL && ok_value->type == PX_BOOL &&
                ok_value->as.boolean) {
                const char *payload_text = px_get_str(root, "payload");
                if (payload_text != NULL) {
                    *response = px_b64_decode(payload_text, response_length);
                    if (*response != NULL) ok = 1;
                }
            } else {
                const char *code = px_get_str(root, "code");
                static const char *codes[] = {"CAPABILITY_DENIED", "NOT_ACTIVE",
                    "NOT_FOUND", "INVALID_REQUEST", "TIMEOUT", "INTERNAL", "CANCELED"};
                px_error(error, "INTERNAL");
                for (size_t i = 0; code != NULL && i < sizeof(codes) / sizeof(codes[0]); i++)
                    if (strcmp(code, codes[i]) == 0) px_error(error, codes[i]);
            }
        }
    }
    px_arena_free(&arena);
    if (!ok && *response == NULL && error != NULL && *error == NULL)
        px_error(error, "INTERNAL");
    return ok;
invalid:
    free(encoded);
    px_error(error, "INVALID_REQUEST");
    return 0;
}

PxPluginProcess *px_plugin_process_start(const PxPluginProcessConfig *config,
    const char **error) {
    px_error(error, NULL);
    if (config == NULL || config->plugin_id == NULL || config->path == NULL ||
        config->arg_count < 0 ||
        (config->arg_count > 0 && config->args == NULL)) {
        px_error(error, "INVALID_REQUEST");
        return NULL;
    }
    if ((size_t)config->arg_count > ((size_t)-1) / sizeof(char *) - 2) {
        px_error(error, "INVALID_REQUEST");
        return NULL;
    }
    for (int index = 0; index < config->arg_count; index++) {
        if (config->args[index] == NULL) {
            px_error(error, "INVALID_REQUEST");
            return NULL;
        }
    }
    PxPluginProcess *host = calloc(1, sizeof(*host));
    if (host == NULL) {
        px_error(error, "INTERNAL");
        return NULL;
    }
#ifdef _WIN32
    host->process = NULL;
    host->job = NULL;
    host->input = NULL;
    host->output = NULL;
#else
    host->pid = 0;
    host->input = -1;
    host->output = -1;
#endif
    host->plugin_id = px_copy(config->plugin_id);
    host->buffer = calloc(1, PX_PLUGIN_FRAME_MAX);
    host->token = config->token != NULL && config->token[0] != '\0'
        ? px_copy(config->token) : px_random_token();
    if (host->plugin_id == NULL || host->buffer == NULL || host->token == NULL)
        goto fail;
#ifdef _WIN32
    {
        char command[32768];
        char *cursor = command;
        char *limit = command + sizeof(command) - 1;
        if (!px_quote(&cursor, limit, config->path)) goto fail;
        for (int index = 0; index < config->arg_count; index++) {
            if (!px_quote_append(&cursor, limit, ' ')) goto fail;
            if (!px_quote(&cursor, limit, config->args[index])) goto fail;
        }
        *cursor = '\0';
        char *environment = px_environment(host->token);
        if (environment == NULL) goto fail;
        SECURITY_ATTRIBUTES attributes = { sizeof(attributes), NULL, TRUE };
        HANDLE stdin_read = NULL, stdin_write = NULL;
        HANDLE stdout_read = NULL, stdout_write = NULL;
        HANDLE stderr_write = INVALID_HANDLE_VALUE;
        HANDLE job = NULL;
        STARTUPINFOA startup;
        PROCESS_INFORMATION process;
        memset(&startup, 0, sizeof(startup));
        memset(&process, 0, sizeof(process));
        BOOL process_created = FALSE;
        if (px_test_fail_stage != 1) {
            stderr_write = CreateFileA("NUL", GENERIC_WRITE,
                FILE_SHARE_READ | FILE_SHARE_WRITE, &attributes, OPEN_EXISTING,
                0, 0);
        }
        if (px_test_fail_stage != 2 &&
            !CreatePipe(&stdin_read, &stdin_write, &attributes, 0)) {
            goto spawn_fail;
        }
        if (px_test_fail_stage != 3 &&
            !CreatePipe(&stdout_read, &stdout_write, &attributes, 0)) {
            goto spawn_fail;
        }
        if (stderr_write == INVALID_HANDLE_VALUE ||
            stderr_write == NULL || stdin_read == NULL ||
            stdin_write == NULL || stdout_read == NULL ||
            stdout_write == NULL) {
            goto spawn_fail;
        }
        SetHandleInformation(stdin_write, HANDLE_FLAG_INHERIT, 0);
        SetHandleInformation(stdout_read, HANDLE_FLAG_INHERIT, 0);
        startup.cb = sizeof(startup);
        startup.dwFlags = STARTF_USESTDHANDLES;
        startup.hStdInput = stdin_read;
        startup.hStdOutput = stdout_write;
        startup.hStdError = stderr_write;
        job = CreateJobObjectA(NULL, NULL);
        if (job != NULL) {
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
            memset(&limits, 0, sizeof(limits));
            limits.BasicLimitInformation.LimitFlags =
                JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                    &limits, sizeof(limits))) {
                CloseHandle(job);
                job = NULL;
            }
        }
        BOOL suspended = job != NULL;
        DWORD create_flags = CREATE_NO_WINDOW |
            (suspended ? CREATE_SUSPENDED : 0);
        BOOL created = CreateProcessA(NULL, command, NULL, NULL, TRUE,
            create_flags, environment, NULL, &startup, &process);
        if (!created) goto spawn_fail;
        process_created = TRUE;
        CloseHandle(stdin_read);
        stdin_read = NULL;
        CloseHandle(stdout_write);
        stdout_write = NULL;
        CloseHandle(stderr_write);
        stderr_write = INVALID_HANDLE_VALUE;
        if (job != NULL && !AssignProcessToJobObject(job, process.hProcess)) {
            CloseHandle(job);
            job = NULL;
        }
        if (suspended && ResumeThread(process.hThread) == (DWORD)-1) {
            goto spawn_fail;
        }
        host->job = job;
        job = NULL;
        host->process = process.hProcess;
        process.hProcess = NULL;
        host->input = stdin_write;
        stdin_write = NULL;
        host->output = stdout_read;
        stdout_read = NULL;
        CloseHandle(process.hThread);
        process.hThread = NULL;
        free(environment);
        environment = NULL;
        goto spawn_done;
    spawn_fail:
        if (process_created) {
            TerminateProcess(process.hProcess, 1);
            WaitForSingleObject(process.hProcess, 1000);
        }
        if (process.hThread != NULL) CloseHandle(process.hThread);
        if (process.hProcess != NULL) CloseHandle(process.hProcess);
        if (job != NULL) CloseHandle(job);
        if (stdin_read != NULL) CloseHandle(stdin_read);
        if (stdin_write != NULL) CloseHandle(stdin_write);
        if (stdout_read != NULL) CloseHandle(stdout_read);
        if (stdout_write != NULL) CloseHandle(stdout_write);
        if (stderr_write != INVALID_HANDLE_VALUE && stderr_write != NULL)
            CloseHandle(stderr_write);
        free(environment);
        goto fail;
    spawn_done:
        (void)0;
    }
#else
    if (!px_spawn(host, config)) goto fail;
#endif
    int start_timeout = config->start_timeout_ms > 0
        ? config->start_timeout_ms : 10000;
    unsigned char *ignored = NULL;
    size_t ignored_length = 0;
    if (!px_call(host, "host.control", "health", NULL, 0, &ignored,
            &ignored_length, error, start_timeout)) {
        free(ignored);
        px_plugin_process_free(host);
        return NULL;
    }
    free(ignored);
    host->invoke_timeout_ms = config->invoke_timeout_ms > 0
        ? config->invoke_timeout_ms : 30000;
    host->active = 1;
    return host;
fail:
    px_plugin_process_free(host);
    if (error != NULL && *error == NULL) px_error(error, "INTERNAL");
    return NULL;
}

int px_plugin_process_invoke(PxPluginProcess *host, const char *service,
    const char *method, const unsigned char *payload, size_t payload_length,
    unsigned char **response, size_t *response_length, const char **error) {
    if (response == NULL || response_length == NULL) {
        px_error(error, "INVALID_REQUEST");
        return 0;
    }
    *response = NULL;
    *response_length = 0;
    if (host == NULL || !host->active) {
        px_error(error, "NOT_ACTIVE");
        return 0;
    }
    if (service == NULL || method == NULL ||
        (payload == NULL && payload_length > 0)) {
        px_error(error, "INVALID_REQUEST");
        return 0;
    }
    return px_call(host, service, method, payload, payload_length, response,
        response_length, error, host->invoke_timeout_ms);
}

int px_plugin_process_is_active(const PxPluginProcess *host) {
    return host != NULL && host->active;
}

void px_plugin_process_stop(PxPluginProcess *host) {
    if (host == NULL) return;
    if (host->active) {
        unsigned char *ignored = NULL;
        size_t ignored_length = 0;
        const char *error = NULL;
        px_call(host, "host.control", "shutdown", NULL, 0, &ignored,
            &ignored_length, &error, 5000);
        free(ignored);
    }
    px_terminate(host);
}

void px_plugin_process_free(PxPluginProcess *host) {
    if (host == NULL) return;
    px_terminate(host);
    free(host->plugin_id);
    free(host->token);
    free(host->buffer);
    free(host);
}

static void px_copy_text(char *target, size_t size, const char *source) {
    if (target == NULL || size == 0) return;
    if (source == NULL) source = "";
    size_t length = strlen(source);
    if (length >= size) length = size - 1;
    memcpy(target, source, length);
    target[length] = '\0';
}

int px_plugin_process_start_simple(const char *plugin_id, const char *path,
    const char *arg, const char *token, void **handle, char *error,
    size_t error_size) {
    const char *args[1];
    PxPluginProcessConfig config;
    const char *detail = NULL;
    if (error != NULL && error_size > 0) error[0] = '\0';
    if (handle == NULL) {
        px_copy_text(error, error_size, "INVALID_REQUEST");
        return 0;
    }
    *handle = NULL;
    args[0] = arg;
    config.plugin_id = plugin_id;
    config.path = path;
    config.args = args;
    config.arg_count = arg == NULL ? 0 : 1;
    config.token = token;
    config.start_timeout_ms = 10000;
    config.invoke_timeout_ms = 30000;
    PxPluginProcess *created = px_plugin_process_start(&config, &detail);
    if (created == NULL) {
        px_copy_text(error, error_size, detail);
        return 0;
    }
    *handle = created;
    return 1;
}

int px_plugin_process_invoke_simple(void *handle, const char *service,
    const char *method, const char *payload, char *response,
    size_t response_size, char *error, size_t error_size) {
    unsigned char *result = NULL;
    size_t result_length = 0;
    const char *detail = NULL;
    if (error != NULL && error_size > 0) error[0] = '\0';
    if (response == NULL || response_size == 0) {
        px_copy_text(error, error_size, "INVALID_REQUEST");
        return 0;
    }
    response[0] = '\0';
    int ok = px_plugin_process_invoke(handle, service, method,
        (const unsigned char *)(payload == NULL ? "" : payload),
        payload == NULL ? 0 : strlen(payload), &result, &result_length,
        &detail);
    if (!ok) {
        px_copy_text(error, error_size, detail);
        return 0;
    }
    if (result_length >= response_size) {
        // Do not report success with a silently truncated payload.
        free(result);
        px_copy_text(error, error_size, "plugin: response exceeds buffer");
        return 0;
    }
    if (result_length > 0) memcpy(response, result, result_length);
    response[result_length] = '\0';
    free(result);
    return 1;
}

void px_plugin_process_stop_simple(void *handle) {
    px_plugin_process_stop(handle);
    px_plugin_process_free(handle);
}
