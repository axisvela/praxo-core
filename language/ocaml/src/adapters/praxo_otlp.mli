type t
val create : ?capacity:int -> ?include_ids:bool -> ?traceparent:string ->
  ?tracestate:string -> ?links:string list ->
  transport:(string -> Praxo_types.json -> unit) -> unit -> t
val observe : t -> Praxo_observation.event -> unit
val pending : t -> int
val dropped : t -> int
val flush : ?limit:int -> t -> int
