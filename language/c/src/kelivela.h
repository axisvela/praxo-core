#ifndef PRAXO_KELIVELA_H
#define PRAXO_KELIVELA_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"

typedef struct {
    int status;
    const char *body;
} PxKelivelaResponse;

typedef bool (*PxKelivelaTransport)(const char *method, const char *url,
    const char *authorization, const char *idempotency_key,
    const char *body, void *ctx, PxKelivelaResponse *response,
    const char **error);

typedef struct {
    const char *endpoint;
    const char *token;
    const char *template_id;
    const char *template_version;
    int ttl_seconds;
    const char *const *capabilities;
    size_t capability_count;
    const char *network;
    const char *isolation;
    const char *cleanup;
    PxKelivelaTransport transport;
    void *transport_ctx;
} PxKelivelaConfig;

typedef struct {
    PxKelivelaConfig config;
    const char *id;
    PxValue *sandbox;
} PxKelivelaSession;

PxKelivelaConfig px_kelivela_config(const char *endpoint, const char *token,
    const char *template_id, const char *template_version,
    PxKelivelaTransport transport, void *ctx);

bool px_kelivela_open(PxArena *arena, const PxKelivelaConfig *config,
    const char *idempotency_key, PxKelivelaSession *session,
    const char **error);
bool px_kelivela_attach(PxArena *arena, const PxKelivelaConfig *config,
    const char *sandbox_id, PxKelivelaSession *session, const char **error);
const char *px_kelivela_read(PxArena *arena, const PxKelivelaSession *session,
    const char *path, const char **error);
PxValue *px_kelivela_write(PxArena *arena, const PxKelivelaSession *session,
    const char *path, const char *content, const char **error);
PxValue *px_kelivela_list(PxArena *arena, const PxKelivelaSession *session,
    const char *path, const char **error);
bool px_kelivela_delete(PxArena *arena, const PxKelivelaSession *session,
    const char *path, bool recursive, const char **error);
PxValue *px_kelivela_execute(PxArena *arena, const PxKelivelaSession *session,
    const char *const *argv, size_t argc, const char *cwd,
    int timeout_ms, const char **error);
bool px_kelivela_close(PxArena *arena, const PxKelivelaSession *session,
    PxValue **out, const char **error);
PxValue *px_kelivela_tools(PxArena *arena);
PxValue *px_kelivela_invoke(PxArena *arena, const PxKelivelaSession *session,
    const char *name, PxValue *arguments, const char **error);

#endif
