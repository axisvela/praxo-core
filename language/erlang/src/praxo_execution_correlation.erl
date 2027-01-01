-module(praxo_execution_correlation).

-export([
    current/0,
    spec_version/0,
    invalid_code/0,
    conflict_code/0,
    propagation_kind/0,
    propagation_version/0,
    mcp_meta_key/0,
    ref_types/0,
    causal_edges/0,
    product_types/0,
    canonical_json/1,
    error_code/1,
    validate_id/1,
    validate_ref/1,
    validate_ref/2,
    validate_ref/3,
    project_ref/1,
    validate_link/1,
    validate_link/2,
    validate_snapshot/1,
    validate_snapshot/2,
    validate_snapshot_untrusted/1,
    validate_traceparent/1,
    format_traceparent/2,
    format_traceparent/3,
    validate_tracestate/1,
    encode_observation/1,
    encode_observation/5,
    decode_observation/1,
    encode_envelope/1,
    decode_envelope/1,
    encode_worker/1,
    decode_worker/1,
    encode_mcp_meta/1,
    decode_mcp_meta/1,
    adopt_context/2,
    adopt_context/3,
    adopt_context/4,
    adopt_worker_context/2,
    adopt_worker_context/3,
    adopt_worker_context/4,
    adopt_mcp_context/2,
    adopt_mcp_context/3,
    adopt_mcp_context/4,
    start_run/2,
    start_run/3,
    start_run/4,
    start_action/2,
    start_attempt/2,
    authorize_retry/1,
    resume_run/2,
    resume_run/3,
    resume_run/4,
    resume_run/5,
    add_causal_link/2,
    add_causal_link/3,
    add_domain_ref/2,
    add_domain_ref/3,
    resolve_context/2,
    resolve_context/3,
    project/1,
    project/2,
    project/3,
    map_ref/3,
    map_ref/4,
    map_nomivela_evidence/1,
    map_eidovela_context/2,
    map_symbivela_record/1,
    map_rheovela_record/1,
    map_aegivela_record/1,
    map_harmovela_envelope/1,
    map_ontovela_assertion/1,
    map_ontovela_effect/1,
    map_kelivela_record/1
]).

-include("praxo_correlation.hrl").

-define(M, praxo_correlation_model).
-define(T, praxo_correlation_transitions).
-define(P, praxo_correlation_propagation).
-define(O, praxo_correlation_observation).
-define(G, praxo_correlation_mapping).

current() ->
    get(?PRAXO_CORRELATION_KEY).

spec_version() -> ?M:spec_version().
invalid_code() -> ?M:invalid_code().
conflict_code() -> ?M:conflict_code().
propagation_kind() -> ?M:propagation_kind().
propagation_version() -> ?M:propagation_version().
mcp_meta_key() -> ?M:mcp_meta_key().
ref_types() -> ?M:ref_types().
causal_edges() -> ?M:causal_edges().
product_types() -> ?G:product_types().
canonical_json(Value) -> ?M:canonical_json(Value).

error_code({error, Code}) -> Code;
error_code(#{code := Code}) -> Code;
error_code(Code) when is_binary(Code) -> Code;
error_code(_) -> <<>>.

validate_id(Value) -> wrap(fun() -> ?M:valid_id(Value) end).
validate_ref(Ref) -> wrap(fun() -> ?M:validate_ref(Ref) end).
validate_ref(Ref, Expected) -> wrap(fun() -> ?M:validate_ref(Ref, Expected) end).
validate_ref(Ref, Expected, Untrusted) ->
    wrap(fun() -> ?M:validate_ref(Ref, Expected, Untrusted) end).
project_ref(Ref) -> wrap(fun() -> ?M:project_ref(Ref) end).
validate_link(Link) -> wrap(fun() -> ?M:validate_link(Link) end).
validate_link(Link, Untrusted) -> wrap(fun() -> ?M:validate_link(Link, Untrusted) end).
validate_snapshot(Snapshot) -> wrap(fun() -> ?M:validate_snapshot(Snapshot) end).
validate_snapshot(Snapshot, Untrusted) ->
    wrap(fun() -> ?M:validate_snapshot(Snapshot, Untrusted) end).
validate_snapshot_untrusted(Snapshot) ->
    wrap(fun() -> ?M:validate_snapshot(Snapshot, true) end).
validate_traceparent(Value) -> wrap(fun() -> ?O:validate_traceparent(Value) end).
format_traceparent(TraceId, SpanId) ->
    wrap(fun() -> ?O:format_traceparent(TraceId, SpanId, <<"01">>) end).
format_traceparent(TraceId, SpanId, Flags) ->
    wrap(fun() -> ?O:format_traceparent(TraceId, SpanId, Flags) end).
validate_tracestate(Value) -> wrap(fun() -> ?O:validate_tracestate(Value) end).

encode_observation(Options) when is_map(Options) ->
    TraceId = opt(Options, <<"trace_id">>, trace_id),
    SpanId = opt(Options, <<"span_id">>, span_id),
    Flags = opt_default(Options, <<"flags">>, flags, <<"01">>),
    Tracestate = opt(Options, <<"tracestate">>, tracestate),
    Traceparent = opt(Options, <<"traceparent">>, traceparent),
    wrap(fun() ->
        ?O:encode_observation(TraceId, SpanId, Flags, Tracestate, Traceparent)
    end);
encode_observation(_) ->
    {error, ?M:invalid_code()}.

encode_observation(TraceId, SpanId, Flags, Tracestate, Traceparent) ->
    wrap(fun() ->
        ?O:encode_observation(TraceId, SpanId, Flags, Tracestate, Traceparent)
    end).

decode_observation(Headers) -> wrap(fun() -> ?O:decode_observation(Headers) end).
encode_envelope(Snapshot) -> wrap(fun() -> ?P:encode_envelope(Snapshot) end).
decode_envelope(Envelope) -> wrap(fun() -> ?P:decode_envelope(Envelope) end).
encode_worker(Snapshot) -> wrap(fun() -> ?P:encode_worker(Snapshot) end).
decode_worker(Payload) -> wrap(fun() -> ?P:decode_worker(Payload) end).
encode_mcp_meta(Snapshot) -> wrap(fun() -> ?P:encode_mcp_meta(Snapshot) end).
decode_mcp_meta(Meta) -> wrap(fun() -> ?P:decode_mcp_meta(Meta) end).

adopt_context(Incoming, LocalRunId) ->
    wrap(fun() -> ?P:adopt_context(Incoming, LocalRunId, undefined, undefined) end).
adopt_context(Incoming, LocalRunId, SessionId) ->
    wrap(fun() -> ?P:adopt_context(Incoming, LocalRunId, SessionId, undefined) end).
adopt_context(Incoming, LocalRunId, SessionId, HostScopeRef) ->
    wrap(fun() -> ?P:adopt_context(Incoming, LocalRunId, SessionId, HostScopeRef) end).
adopt_worker_context(Payload, LocalRunId) ->
    wrap(fun() -> ?P:adopt_worker_context(Payload, LocalRunId, undefined, undefined) end).
adopt_worker_context(Payload, LocalRunId, SessionId) ->
    wrap(fun() -> ?P:adopt_worker_context(Payload, LocalRunId, SessionId, undefined) end).
adopt_worker_context(Payload, LocalRunId, SessionId, HostScopeRef) ->
    wrap(fun() -> ?P:adopt_worker_context(Payload, LocalRunId, SessionId, HostScopeRef) end).
adopt_mcp_context(Meta, LocalRunId) ->
    wrap(fun() -> ?P:adopt_mcp_context(Meta, LocalRunId, undefined, undefined) end).
adopt_mcp_context(Meta, LocalRunId, SessionId) ->
    wrap(fun() -> ?P:adopt_mcp_context(Meta, LocalRunId, SessionId, undefined) end).
adopt_mcp_context(Meta, LocalRunId, SessionId, HostScopeRef) ->
    wrap(fun() -> ?P:adopt_mcp_context(Meta, LocalRunId, SessionId, HostScopeRef) end).

start_run(Parent, RunId) ->
    wrap(fun() -> ?T:start_run(Parent, RunId, undefined, #{}) end).
start_run(Parent, RunId, SessionId) ->
    wrap(fun() -> ?T:start_run(Parent, RunId, SessionId, #{}) end).
start_run(Parent, RunId, SessionId, Host) ->
    wrap(fun() -> ?T:start_run(Parent, RunId, SessionId, Host) end).

start_action(Snapshot, ActionId) ->
    wrap(fun() -> ?T:start_action(Snapshot, ActionId) end).
start_attempt(Snapshot, AttemptId) ->
    wrap(fun() -> ?T:start_attempt(Snapshot, AttemptId) end).
authorize_retry(Input) -> wrap(fun() -> ?T:authorize_retry(Input) end).

resume_run(Previous, NewRunId) ->
    wrap(fun() -> ?T:resume_run(Previous, NewRunId, undefined, <<"resume-of">>, undefined) end).
resume_run(Previous, NewRunId, CheckpointRef) ->
    wrap(fun() -> ?T:resume_run(Previous, NewRunId, CheckpointRef, <<"resume-of">>, undefined) end).
resume_run(Previous, NewRunId, CheckpointRef, Relation) ->
    wrap(fun() -> ?T:resume_run(Previous, NewRunId, CheckpointRef, Relation, undefined) end).
resume_run(Previous, NewRunId, CheckpointRef, Relation, HostScopeRef) ->
    wrap(fun() ->
        ?T:resume_run(Previous, NewRunId, CheckpointRef, Relation, HostScopeRef)
    end).

add_causal_link(Snapshot, Link) -> wrap(fun() -> ?T:add_causal_link(Snapshot, Link, false) end).
add_causal_link(Snapshot, Link, Untrusted) ->
    wrap(fun() -> ?T:add_causal_link(Snapshot, Link, Untrusted) end).
add_domain_ref(Snapshot, Ref) -> wrap(fun() -> ?T:add_domain_ref(Snapshot, Ref, false) end).
add_domain_ref(Snapshot, Ref, Untrusted) ->
    wrap(fun() -> ?T:add_domain_ref(Snapshot, Ref, Untrusted) end).
resolve_context(Explicit, Ambient) ->
    wrap(fun() -> ?T:resolve_context(Explicit, Ambient, false) end).
resolve_context(Explicit, Ambient, UntrustedExplicit) ->
    wrap(fun() -> ?T:resolve_context(Explicit, Ambient, UntrustedExplicit) end).
project(Snapshot) -> wrap(fun() -> ?T:project(Snapshot, false, false) end).
project(Snapshot, IncludeScopeRef) ->
    wrap(fun() -> ?T:project(Snapshot, IncludeScopeRef, false) end).
project(Snapshot, IncludeScopeRef, IncludeDomainRefs) ->
    wrap(fun() -> ?T:project(Snapshot, IncludeScopeRef, IncludeDomainRefs) end).

map_ref(Product, Kind, Record) ->
    wrap(fun() -> ?G:map_ref(Product, Kind, Record, false) end).
map_ref(Product, Kind, Record, Trusted) ->
    wrap(fun() -> ?G:map_ref(Product, Kind, Record, Trusted) end).
map_nomivela_evidence(Record) ->
    wrap(fun() -> ?G:map_nomivela_evidence(Record) end).
map_eidovela_context(Record, Profile) ->
    wrap(fun() -> ?G:map_eidovela_context(Record, Profile) end).
map_symbivela_record(Record) ->
    wrap(fun() -> ?G:map_symbivela_record(Record) end).
map_rheovela_record(Record) ->
    wrap(fun() -> ?G:map_rheovela_record(Record) end).
map_aegivela_record(Record) ->
    wrap(fun() -> ?G:map_aegivela_record(Record) end).
map_harmovela_envelope(Record) ->
    wrap(fun() -> ?G:map_harmovela_envelope(Record) end).
map_ontovela_assertion(Record) ->
    wrap(fun() -> ?G:map_ontovela_assertion(Record) end).
map_ontovela_effect(Record) ->
    wrap(fun() -> ?G:map_ontovela_effect(Record) end).
map_kelivela_record(Record) ->
    wrap(fun() -> ?G:map_kelivela_record(Record) end).

wrap(Fun) ->
    try
        {ok, Fun()}
    catch
        error:{praxo_correlation_error, Code, _Detail} -> {error, Code};
        error:{praxo_correlation_error, Code} -> {error, Code}
    end.

opt(Map, StringKey, AtomKey) ->
    case maps:is_key(StringKey, Map) of
        true -> maps:get(StringKey, Map);
        false -> maps:get(AtomKey, Map, undefined)
    end.

opt_default(Map, StringKey, AtomKey, Default) ->
    case opt(Map, StringKey, AtomKey) of
        undefined -> Default;
        null -> Default;
        Value -> Value
    end.
