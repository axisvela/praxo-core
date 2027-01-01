#include "praxo_core.h"
#include "praxo_execution.h"

#include <ctype.h>
#include <limits.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "portable_clock.h"

#if !defined(_WIN32)
#include <pthread.h>
#endif

typedef struct {
    const char *name;
    const char *id;
    char action_id[320];
    char *arguments_json;
    char *result_json;
    const char *error;
    int owns_result;
    int skip;
} CAgentJob;

#if !defined(_WIN32)
typedef struct {
    const PxAgentOptions *options;
    CAgentJob *job;
    PxExecutionCorrelation correlation;
    int has_correlation;
    void *lifecycle;
} CWorker;
#endif

struct PxSink {
    PxArena *arena;
    int mode;
    const char **kinds;
    size_t kind_count;
    PxSink *target;
    const char **predicate;
    size_t predicate_count;
    PxSink **children;
    size_t child_count;
};

static const char *copy_text(PxArena *arena, const char *text) {
    return px_arena_strdup(arena, text == NULL ? "" : text);
}

static bool same_text(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static bool in_list(const char **values, size_t count, const char *value) {
    for (size_t index = 0; index < count; index++) {
        if (same_text(values[index], value)) {
            return true;
        }
    }
    return false;
}

void px_memory_init(PxMemoryStore *store) {
    store->records = NULL;
    store->len = 0;
    store->sequence = 0;
}

bool px_memory_put(PxArena *arena, PxMemoryStore *store, const char *session,
        const char *id, const char *frame, const char *content,
        const char *created_at, PxMemoryRecord *out) {
    PxMemoryRecord record;
    char generated[128];
    record.session = copy_text(arena, session);
    if (id == NULL || id[0] == '\0') {
        snprintf(generated, sizeof(generated), "mem-%d-%d", store->sequence, store->sequence);
        record.id = copy_text(arena, generated);
        store->sequence++;
    } else {
        record.id = copy_text(arena, id);
    }
    record.frame = copy_text(arena, frame);
    record.content = copy_text(arena, content);
    if (created_at == NULL || created_at[0] == '\0') {
        snprintf(generated, sizeof(generated), "%d", store->sequence);
        record.created_at = copy_text(arena, generated);
    } else {
        record.created_at = copy_text(arena, created_at);
    }
    PxMemoryRecord *next = px_arena_alloc(arena, sizeof(PxMemoryRecord) * (store->len + 1));
    if (store->len > 0) {
        memcpy(next, store->records, sizeof(PxMemoryRecord) * store->len);
    }
    next[store->len] = record;
    store->records = next;
    store->len++;
    if (out != NULL) {
        *out = record;
    }
    return true;
}

static bool contains_case_insensitive(const char *haystack, const char *needle) {
    size_t size = strlen(needle);
    if (size == 0) {
        return true;
    }
    for (const char *cursor = haystack; *cursor != '\0'; cursor++) {
        size_t index = 0;
        while (index < size && cursor[index] != '\0'
                && tolower((unsigned char)cursor[index]) == tolower((unsigned char)needle[index])) {
            index++;
        }
        if (index == size) {
            return true;
        }
    }
    return false;
}

static int compare_records(const void *left, const void *right) {
    const PxMemoryRecord *a = (const PxMemoryRecord *)left;
    const PxMemoryRecord *b = (const PxMemoryRecord *)right;
    return strcmp(b->created_at, a->created_at);
}

size_t px_memory_search(PxArena *arena, const PxMemoryStore *store,
        const char *session, const char *query, int limit, PxMemoryRecord **out) {
    PxMemoryRecord *matches = px_arena_alloc(arena, sizeof(PxMemoryRecord) * (store->len + 1));
    size_t count = 0;
    const char *needle = query == NULL ? "" : query;
    for (size_t index = 0; index < store->len; index++) {
        const PxMemoryRecord *record = &store->records[index];
        if (!same_text(record->session, session)) {
            continue;
        }
        if (!contains_case_insensitive(record->content, needle)) {
            continue;
        }
        matches[count++] = *record;
    }
    qsort(matches, count, sizeof(PxMemoryRecord), compare_records);
    if (limit > 0 && (size_t)limit < count) {
        count = (size_t)limit;
    }
    *out = matches;
    return count;
}

PxSink *px_sink_new(PxArena *arena) {
    PxSink *sink = px_arena_alloc(arena, sizeof(PxSink));
    memset(sink, 0, sizeof(PxSink));
    sink->arena = arena;
    return sink;
}

PxSink *px_sink_multi(PxArena *arena, PxSink **sinks, size_t count) {
    PxSink *sink = px_sink_new(arena);
    sink->mode = 1;
    sink->children = px_arena_alloc(arena, sizeof(PxSink *) * count);
    sink->child_count = count;
    for (size_t index = 0; index < count; index++) {
        sink->children[index] = sinks[index];
    }
    return sink;
}

PxSink *px_sink_filter(PxArena *arena, PxSink *target,
        const char **predicate, size_t count) {
    PxSink *sink = px_sink_new(arena);
    sink->mode = 2;
    sink->target = target;
    sink->predicate = predicate;
    sink->predicate_count = count;
    return sink;
}

PxSink *px_sink_pii_redacted(PxArena *arena, PxSink *target) {
    PxSink *sink = px_sink_new(arena);
    sink->mode = 3;
    sink->target = target;
    return sink;
}

bool px_sink_emit_checked(PxSink *sink, const PxEvent *event,
        const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (sink == NULL || event == NULL) {
        if (error != NULL) {
            *error = "INVALID_REQUEST";
        }
        return false;
    }
    if (sink->mode == 1) {
        for (size_t index = 0; index < sink->child_count; index++) {
            if (!px_sink_emit_checked(sink->children[index], event, error)) {
                return false;
            }
        }
        return true;
    }
    if (sink->mode == 2) {
        if (sink->predicate == NULL
                || in_list(sink->predicate, sink->predicate_count, event->kind)) {
            return px_sink_emit_checked(sink->target, event, error);
        }
        return true;
    }
    if (sink->mode == 3) {
        if (sink->target == NULL) {
            return true;
        }
        PxEvent redacted = *event;
        if (event->data != NULL) {
            const char *redaction_error = NULL;
            redacted.data = px_redact_event_value(sink->arena, event->data,
                &redaction_error);
            if (redaction_error != NULL || redacted.data == NULL) {
                if (error != NULL) {
                    *error = redaction_error == NULL
                        ? "POLICY_ERROR" : redaction_error;
                }
                return false;
            }
        }
        return px_sink_emit_checked(sink->target, &redacted, error);
    }
    const char **next = px_arena_alloc(sink->arena, sizeof(char *) * (sink->kind_count + 1));
    if (sink->kind_count > 0) {
        memcpy(next, sink->kinds, sizeof(char *) * sink->kind_count);
    }
    next[sink->kind_count] = event->kind;
    sink->kinds = next;
    sink->kind_count++;
    return true;
}

void px_sink_emit(PxSink *sink, const PxEvent *event) {
    px_sink_emit_checked(sink, event, NULL);
}

size_t px_sink_kinds(const PxSink *sink, const char ***out) {
    if (sink->mode == 2 || sink->mode == 3) {
        return px_sink_kinds(sink->target, out);
    }
    if (sink->mode == 1) {
        *out = NULL;
        return 0;
    }
    *out = sink->kinds;
    return sink->kind_count;
}

size_t px_sink_child_count(const PxSink *sink) {
    return sink->child_count;
}

const PxSink *px_sink_child(const PxSink *sink, size_t index) {
    return index < sink->child_count ? sink->children[index] : NULL;
}

void px_checkpoint_init(PxAllowlist *allow) {
    allow->kinds = NULL;
    allow->len = 0;
}

bool px_checkpoint_register(PxArena *arena, PxAllowlist *allow, const char *kind) {
    if (kind == NULL || kind[0] == '\0') {
        return false;
    }
    if (in_list(allow->kinds, allow->len, kind)) {
        return true;
    }
    const char **next = px_arena_alloc(arena, sizeof(char *) * (allow->len + 1));
    if (allow->len > 0) {
        memcpy(next, allow->kinds, sizeof(char *) * allow->len);
    }
    next[allow->len] = kind;
    allow->kinds = next;
    allow->len++;
    return true;
}

const char *px_checkpoint_marshal(PxArena *arena, const PxAllowlist *allow,
        const char *kind, PxValue *value, char **out) {
    if (!in_list(allow->kinds, allow->len, kind)) {
        return "CHECKPOINT_TYPE_NOT_ALLOWED";
    }
    PxValue *envelope = px_obj(arena);
    px_obj_set(arena, envelope, "type", px_str(arena, kind));
    px_obj_set(arena, envelope, "data", value);
    *out = px_stringify(arena, envelope);
    return NULL;
}

const char *px_checkpoint_unmarshal(PxArena *arena, const PxAllowlist *allow,
        const char *data, PxValue **out) {
    PxValue *envelope = px_parse(arena, data);
    if (envelope == NULL || envelope->type != PX_OBJ) {
        return "CHECKPOINT_ERROR";
    }
    const char *kind = px_get_str(envelope, "type");
    if (kind == NULL || !in_list(allow->kinds, allow->len, kind)) {
        return "CHECKPOINT_TYPE_NOT_ALLOWED";
    }
    PxValue *value = px_obj_get(envelope, "data");
    *out = value == NULL ? px_null(arena) : value;
    return NULL;
}

#include "core_path.inc"
PxValue *px_tool_spec(PxArena *arena, const char *name,
        const char *description, PxValue *parameters, const char *risk) {
    PxValue *spec = px_obj(arena);
    px_obj_set(arena, spec, "name", px_str(arena, name == NULL ? "" : name));
    px_obj_set(arena, spec, "description",
        px_str(arena, description == NULL ? "" : description));
    if (parameters != NULL && parameters->type == PX_OBJ) {
        px_obj_set(arena, spec, "parameters", parameters);
    } else {
        PxValue *defaults = px_obj(arena);
        px_obj_set(arena, defaults, "type", px_str(arena, "object"));
        px_obj_set(arena, spec, "parameters", defaults);
    }
    if (risk != NULL && risk[0] != '\0') {
        px_obj_set(arena, spec, "risk", px_str(arena, risk));
    }
    return spec;
}

#include "core_agent.inc"
#include "core_lifecycle.inc"
#include "core_agent_run.inc"
