type event = {
  phase : string;
  name : string;
  id : string;
  parent_id : string;
  run_id : string;
  action_id : string;
  attempt_id : string;
  at : float;
  duration : float;
  outcome : string;
  code : string;
  category : string;
  operation : string;
}
type observer = event -> unit
type scope
val uuid : unit -> string
val with_observer : observer -> (unit -> 'a) -> 'a
val with_error_mapper : (exn -> exn) -> (unit -> 'a) -> 'a
val start : ?run_id:string -> string -> scope
val within : scope -> (unit -> 'a) -> 'a
val finish : ?error:exn -> scope -> unit
val protect : ?run_id:string -> string -> (unit -> 'a) -> 'a
val attempt : string -> (unit -> 'a) -> 'a
val provider_retry : max_attempts:int -> retry:(exn -> bool) -> (unit -> 'a) -> 'a
