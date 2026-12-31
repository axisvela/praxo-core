module Correlation

using ..Errors: PraxoError

export SUPPORTED_CONTRACT, PROFILE_NAME, PROPAGATION_VERSION, PROPAGATION_KIND,
       MCP_META_KEY, INVALID_CODE, CONFLICT_CODE,
       ERROR_CODE_INVALID, ERROR_CODE_CONFLICT,
       validate_id, validate_ref, project_ref, validate_link,
       validate, validate_untrusted, start_run, start_action, start_attempt,
       authorize_retry, resume_run, add_causal_link, add_domain_ref,
       resolve_context, project, canonical_json, new_id,
       validate_traceparent, format_traceparent, validate_tracestate,
       encode_observation, decode_observation, encode_envelope, decode_envelope,
       encode_worker, decode_worker, encode_mcp_meta, decode_mcp_meta,
       adopt_context, adopt_worker_context, adopt_mcp_context,
       map_ref, map_nomivela_evidence, map_eidovela_context,
       map_symbivela_record, map_rheovela_record, map_aegivela_record,
       map_harmovela_envelope, map_ontovela_assertion, map_ontovela_effect,
       map_kelivela_record, PRODUCT_TYPES, REF_TYPES, CAUSAL_EDGES

include("correlation/Profile.jl")
include("correlation/Types.jl")
include("correlation/Propagation.jl")
include("correlation/Mapping.jl")

end
