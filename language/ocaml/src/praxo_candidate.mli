(** Unreleased opt-in OCaml candidate for execution contract 0.3.0.

    This surface is separate from the released {!Praxo_core} API and does not
    change the shipped permissive default or [spec_version]. *)

val candidate_version : string
(** Candidate API version, distinct from the released package version. *)

val target_spec_version : string
(** Target execution contract; the released [Praxo_core.spec_version] is unchanged. *)

type failure = {
  failure_code : string;
  failure_category : string;
  failure_operation : string;
  failure_cause : exn;
}

exception Execution_failure of failure
(** Candidate-only failure carrying a bounded classification and a local native cause. *)

module Boundary : sig
  val classify : string -> exn -> failure
  (** Classify at an owning operation, preserving trusted framework identity. *)

  val project : exn -> failure
  (** Allowlisted [code]/[category]/[operation] projection; fail closed to [EXECUTION_INTERNAL]. *)

  val at : string -> exn -> exn
  (** Wrap an error at a boundary; an existing candidate failure is returned unchanged. *)

  val call : string -> (unit -> 'a) -> 'a
  (** Run a thunk, classifying any raised native error at the boundary. *)
end

type options = {
  base : Praxo_core.agent_options;
  scope : string list option;
  allow_no_policy : bool;
  allow_all_tools : bool;
}

val options : Praxo_core.model -> options
(** Defaults: omitted scope, both opt-outs off; the model is required by type. *)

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
