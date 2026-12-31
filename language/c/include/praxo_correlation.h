#ifndef PRAXO_CORRELATION_H
#define PRAXO_CORRELATION_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"

#define PRAXO_CORRELATION_SPEC_VERSION "0.5.0"
#define PRAXO_CORRELATION_INVALID "AGENT_CORRELATION_INVALID"
#define PRAXO_CORRELATION_CONFLICT "AGENT_CORRELATION_CONFLICT"

#ifdef __cplusplus
extern "C" {
#endif

bool px_correlation_validate(PxArena *arena, const PxValue *snapshot,
    bool untrusted, PxValue **out, const char **error);
bool px_correlation_validate_ref(PxArena *arena, const PxValue *ref,
    const char *const *allowed_types, size_t allowed_count, bool untrusted,
    PxValue **out, const char **error);
bool px_correlation_validate_link(PxArena *arena, const PxValue *link,
    bool untrusted, PxValue **out, const char **error);

bool px_correlation_start_run(PxArena *arena, const PxValue *parent,
    const char *run_id, const char *session_id, const PxValue *host,
    PxValue **out, const char **error);
bool px_correlation_start_action(PxArena *arena, const PxValue *snapshot,
    const char *action_id, PxValue **out, const char **error);
bool px_correlation_start_attempt(PxArena *arena, const PxValue *snapshot,
    const char *attempt_id, PxValue **out, const char **error);
bool px_correlation_authorize_retry(PxArena *arena, const PxValue *input,
    PxValue **out, const char **error);
bool px_correlation_resume_run(PxArena *arena, const PxValue *previous,
    const char *new_run_id, const PxValue *checkpoint_ref,
    const char *relation, const PxValue *host_scope_ref, PxValue **out,
    const char **error);
bool px_correlation_add_causal_link(PxArena *arena, const PxValue *snapshot,
    const PxValue *link, bool untrusted, PxValue **out,
    const char **error);
bool px_correlation_add_domain_ref(PxArena *arena, const PxValue *snapshot,
    const PxValue *ref, bool untrusted, PxValue **out, const char **error);
bool px_correlation_resolve_context(PxArena *arena,
    const PxValue *explicit_ctx, const PxValue *ambient,
    bool untrusted_explicit, PxValue **out, const char **error);
bool px_correlation_project(PxArena *arena, const PxValue *snapshot,
    bool include_scope_ref, bool include_domain_refs, PxValue **out,
    const char **error);

bool px_correlation_validate_traceparent(PxArena *arena,
    const PxValue *value, PxValue **out, const char **error);
bool px_correlation_format_traceparent(PxArena *arena, const char *trace_id,
    const char *span_id, const char *flags, PxValue **out,
    const char **error);
bool px_correlation_validate_tracestate(PxArena *arena,
    const PxValue *value, PxValue **out, const char **error);
bool px_correlation_encode_observation(PxArena *arena, const PxValue *input,
    PxValue **out, const char **error);
bool px_correlation_decode_observation(PxArena *arena, const PxValue *headers,
    PxValue **out, const char **error);
bool px_correlation_encode_envelope(PxArena *arena, const PxValue *snapshot,
    PxValue **out, const char **error);
bool px_correlation_decode_envelope(PxArena *arena, const PxValue *envelope,
    PxValue **out, const char **error);
bool px_correlation_encode_worker(PxArena *arena, const PxValue *snapshot,
    PxValue **out, const char **error);
bool px_correlation_decode_worker(PxArena *arena, const PxValue *payload,
    PxValue **out, const char **error);
bool px_correlation_encode_mcp_meta(PxArena *arena, const PxValue *snapshot,
    PxValue **out, const char **error);
bool px_correlation_decode_mcp_meta(PxArena *arena, const PxValue *meta,
    PxValue **out, const char **error);
bool px_correlation_adopt_context(PxArena *arena, const PxValue *incoming,
    const char *local_run_id, const char *session_id,
    const PxValue *host_scope_ref, PxValue **out, const char **error);
bool px_correlation_adopt_worker_context(PxArena *arena,
    const PxValue *payload, const char *local_run_id,
    const char *session_id, const PxValue *host_scope_ref, PxValue **out,
    const char **error);
bool px_correlation_adopt_mcp_context(PxArena *arena, const PxValue *meta,
    const char *local_run_id, const char *session_id,
    const PxValue *host_scope_ref, PxValue **out, const char **error);

bool px_correlation_map_ref(PxArena *arena, const char *product,
    const char *kind, const PxValue *record, bool trusted, PxValue **out,
    const char **error);
bool px_correlation_map_nomivela_evidence(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_eidovela_context(PxArena *arena,
    const PxValue *record, const char *profile, PxValue **out,
    const char **error);
bool px_correlation_map_symbivela_record(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_rheovela_record(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_aegivela_record(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_harmovela_envelope(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_ontovela_assertion(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_ontovela_effect(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);
bool px_correlation_map_kelivela_record(PxArena *arena,
    const PxValue *record, PxValue **out, const char **error);

#ifdef __cplusplus
}
#endif

#endif
