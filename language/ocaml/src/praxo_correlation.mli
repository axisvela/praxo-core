(** Native OCaml SPEC 0.5.0 ExecutionCorrelation profile. *)

type json = Praxo_types.json

exception Correlation_error of string * string

val invalid_code : string
val conflict_code : string
val spec_version : string
val profile_name : string
val propagation_version : string
val propagation_kind : string
val mcp_meta_key : string

val canonical_json : json -> string
val byte_length : json -> int
val new_id : unit -> string

val validate_id : json -> string
val validate_ref : json -> string list option -> bool -> json
val project_ref : json -> json
val validate_link : json -> bool -> json
val validate_snapshot : json -> json
val validate_snapshot_untrusted : json -> json

val start_run : json option -> json -> json option -> json option -> json
val start_action : json -> json -> json
val start_attempt : json -> json -> json
val authorize_retry : json -> json
val resume_run : json -> json -> json option -> json -> json option -> json
val add_causal_link : json -> json -> bool -> json
val add_domain_ref : json -> json -> bool -> json
val resolve_context : json option -> json option -> bool -> json
val project : json -> bool -> bool -> json

val validate_traceparent : json -> json
val format_traceparent : json -> json -> json -> json
val validate_tracestate : json -> json
val encode_observation : json option -> json option -> json -> json option -> json option -> json
val decode_observation : json -> json
val encode_envelope : json -> json
val decode_envelope : json -> json
val encode_worker : json -> string
val decode_worker : json -> json
val encode_mcp_meta : json -> json
val decode_mcp_meta : json -> json
val adopt_context : json -> json -> json option -> json option -> json
val adopt_worker_context : json -> json -> json option -> json option -> json
val adopt_mcp_context : json -> json -> json option -> json option -> json

val map_ref : json -> json -> json -> bool -> json
val map_nomivela_evidence : json -> json
val map_eidovela_context : json -> json -> json
val map_symbivela_record : json -> json
val map_rheovela_record : json -> json
val map_aegivela_record : json -> json
val map_harmovela_envelope : json -> json
val map_ontovela_assertion : json -> json
val map_ontovela_effect : json -> json
val map_kelivela_record : json -> json
