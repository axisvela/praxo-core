type diagnostic = Praxo_contract04_diag.diagnostic

type cleanup_ctx = {
  remaining : unit -> float;
  expired : unit -> bool;
  cancelled : unit -> bool;
  check : unit -> unit;
}

type transport = {
  close_fn : (cleanup_ctx -> unit) option;
  name : string;
}

exception Cleanup_timeout
exception Cleanup_incomplete of string
exception Cleanup_failure of string
exception Open_pending of (unit -> transport option)
exception Partial_open of transport

type lifetime

val cleanup_failed : string
val cleanup_incomplete : string

val create_lifetime :
  ?clock:(unit -> float) ->
  ?open_timeout:float ->
  ?cleanup_timeout:float ->
  ?cancelled:(unit -> bool) ->
  unit -> (lifetime, string) result

val is_cancelled : lifetime -> bool
val own : lifetime -> string list -> (cleanup_ctx -> unit) -> unit
val open_transport :
  lifetime -> string list -> (unit -> transport option) ->
  (transport, diagnostic) result
val release : lifetime -> diagnostic list
