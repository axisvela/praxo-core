(** Released OCaml execution contract 0.3.0 surface.

    This module is separate from the {!Praxo_core} compatibility API. The
    released [Praxo_core.spec_version] is [0.3.0]; the permissive legacy loop
    remains available through {!Praxo_core.run_agent}. *)

val candidate_version : string
(** Released API version, distinct from the released contract version. *)

val target_spec_version : string
(** Target execution contract, currently [0.3.0]. *)

val released_spec_version : string
(** Released execution contract bound by this module, currently [0.3.0]. *)

type outcome_record = Praxo_core.outcome_record = {
  outcome_run_id : string;
  outcome_session_id : string;
  outcome_state : string;
  outcome_reason : string;
  outcome_effect_certainty : string;
  outcome_retry_authorized : bool;
}
type outcome_ledger = Praxo_core.outcome_ledger = {
  record_outcome : outcome_record -> unit;
}
type memory_outcome_ledger = Praxo_core.memory_outcome_ledger

val attach_secondary : exn -> exn -> exn
val secondary_errors : exn -> exn list
val attach_result_secondary : Praxo_core.run_result -> exn -> Praxo_core.run_result
val result_secondary_errors : Praxo_core.run_result -> exn list
val with_deadline_context : float -> (unit -> 'a) -> 'a
val current_deadline : unit -> float option
val remaining_time : unit -> float option
val deadline_expired : unit -> bool
val deadline_owned : unit -> bool
val validate_outcome_record : outcome_record -> unit
val memory_outcome_ledger : unit -> memory_outcome_ledger
val memory_outcome_ledger_record : memory_outcome_ledger -> outcome_record -> unit
val memory_outcome_ledger_load : memory_outcome_ledger -> string -> outcome_record option
val memory_outcome_ledger_records : memory_outcome_ledger -> outcome_record list
val outcome_ledger_of_memory : memory_outcome_ledger -> outcome_ledger
val record_run_outcome : outcome_ledger option -> string -> string -> string -> string -> unit

type failure = {
  failure_code : string;
  failure_category : string;
  failure_operation : string;
  failure_cause : exn;
}

exception Execution_failure of failure
(** Failure carrying a bounded classification and a local native cause. *)

module Boundary : sig
  val classify : string -> exn -> failure
  (** Classify at an owning operation, preserving trusted framework identity. *)

  val project : exn -> failure
  (** Allowlisted [code]/[category]/[operation] projection; fail closed to [EXECUTION_INTERNAL]. *)

  val at : string -> exn -> exn
  (** Wrap an error at a boundary; an existing failure is returned unchanged. *)

  val call : string -> (unit -> 'a) -> 'a
  (** Run a thunk, classifying any raised native error at the boundary. *)
end

type model_middleware = Praxo_core.model -> Praxo_core.model
(** Declared model wrapper around one base model call. *)

type tool_middleware = Praxo_core.tool_invocation -> Praxo_core.tool_invocation
(** Declared tool-call rewrite applied before authorization. *)

type tool_result_observer =
  Praxo_core.tool_invocation -> Praxo_core.json -> exn option -> unit
(** Batch outcome observer receiving the final call, live value and any classified error. *)

type cleanup = Praxo_core.run_result option -> exn option -> unit
(** Post-run cleanup callback; failures are secondary to a primary error. *)

type options = {
  base : Praxo_core.agent_options;
  scope : string list option;
  allow_no_policy : bool;
  allow_all_tools : bool;
  tool_middleware : tool_middleware list;
  model_middleware : model_middleware list;
  on_tool_result : tool_result_observer option;
  cancellation : (unit -> bool) option;
  cleanups : cleanup list;
}

val options : Praxo_core.model -> options
(** Defaults: omitted scope, both opt-outs off, no middleware, no cancellation. *)

val all_registered_tools : options -> options
(** Snapshot registered tool names into an explicit scope at assembly time. *)

val allow_without_policy : options -> options
(** Independent explicit Policy opt-out. *)

val allow_all_registered_tools : options -> options
(** Independent explicit tool-scope opt-out. *)

val run : options -> Praxo_core.session -> string -> Praxo_core.run_result
(** Revalidate and copy effective configuration at entry, then run the bounded loop. *)

val run_stream :
  options -> Praxo_core.session -> string -> (string -> unit) -> Praxo_core.run_result
(** Run with a delivery callback; unsupported streaming is distinct from delivery failure. *)

type effect_certainty = Committed | No_effect | Unknown
(** Independent effect certainty, never inferred from a reason code. *)

val effect_certainty_name : effect_certainty -> string
(** Stable [committed], [no-effect] or [unknown] name. *)

val effect_certainties : string list
(** Bounded effect certainty names. *)

val execution_states : string list
(** Bounded execution outcome states. *)

val metric_fields : string list
(** Bounded metric label names: [code], [category], [operation]. *)

type execution_outcome = {
  outcome_state : string;
  outcome_reason : string;
  outcome_certainty : effect_certainty;
  outcome_retry : bool;
}
(** Independent execution state, reason and effect certainty. *)

val effects :
  ?effect_verified:bool ->
  ?pre_effect_verified:bool ->
  ?retry_safe:bool -> unit -> effect_certainty * bool
(** Derive certainty from explicit evidence; contradictory evidence is rejected. *)

val execution_outcome :
  string -> string -> effect_certainty -> ?retry_authorized:bool ->
  unit -> execution_outcome
(** Combine state, reason and explicit certainty; unknown certainty never authorizes retry. *)

val outcome :
  ?effect_verified:bool ->
  ?pre_effect_verified:bool ->
  ?retry_safe:bool -> string -> string -> execution_outcome
(** Convenience outcome using {!effects}; a reason code alone never proves certainty. *)

val metric_labels : (string * string) list -> (string * string) list
(** Allowlisted metric labels validated against the finite catalog. *)

val metric_labels_from_error : exn -> (string * string) list
(** Bounded metric labels derived from an error projection. *)
