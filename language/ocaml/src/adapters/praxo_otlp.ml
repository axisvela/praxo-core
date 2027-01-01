open Praxo_types
open Praxo_observation

type span = { trace : string; span : string; parent : string; started : float }
type t = {
  capacity : int; include_ids : bool;
  remote : (string * string * string * bool) option;
  tracestate : string; links : json list;
  transport : string -> json -> unit;
  active : (string, span) Hashtbl.t;
  queue : (string * json) Queue.t;
  mutable dropped : int;
  mutable flushing : bool;
}
let str value = String value
let attr key value = Object [
  ("key", str key); ("value", Object [("stringValue", str value)])]
let parse_parent = Praxo_correlation_propagation.parse_traceparent_text
let create ?(capacity = 1024) ?(include_ids = false) ?traceparent
    ?(tracestate = "") ?(links = []) ~transport () =
  if capacity < 1 || capacity > 65536 then invalid_arg "otlp: queue capacity";
  let remote = Option.map parse_parent traceparent in
  if tracestate <> "" then begin
    if remote = None then invalid_arg "otlp: tracestate without traceparent";
    ignore (Praxo_correlation_propagation.validate_tracestate (String tracestate))
  end;
  if List.length links > 16 then invalid_arg "otlp: links limit";
  let links = List.map (fun text ->
    let trace, span, flags, _ = parse_parent text in
    Object [("traceId", str trace); ("spanId", str span);
      ("flags", Number (float_of_int (int_of_string ("0x" ^ flags))))]) links in
  { capacity; include_ids; remote; tracestate; links; transport;
    active = Hashtbl.create 16; queue = Queue.create (); dropped = 0; flushing = false }
let pending adapter = Queue.length adapter.queue
let dropped adapter = adapter.dropped
let enqueue adapter path payload =
  if pending adapter >= adapter.capacity then adapter.dropped <- adapter.dropped + 1
  else Queue.add (path, payload) adapter.queue
let hex () = String.concat "" (String.split_on_char '-' (uuid ()))
let nanos seconds = str (Int64.to_string (Int64.of_float (seconds *. 1e9)))
let known value values fallback = if List.mem value values then value else fallback
let codes = ["OK"; "AGENT_CANCELLED"; "AGENT_DEADLINE_EXCEEDED";
  "AGENT_POLICY_DENIED"; "PROVIDER_HTTP"; "TOOL_NOT_FOUND"; "EXECUTION_INTERNAL"]
let categories = [""; "cancellation"; "timeout"; "policy"; "provider"; "tool"; "internal"]
let names = ["agent.run"; "policy.evaluate"; "model.generate"; "model.attempt";
  "tool.invoke"; "tool.attempt"]
let outcomes = ["completed"; "policy-denied"; "failed"; "cancelled"; "timeout"; "unknown"]
let operations = ["run.execute"; "policy.authorize"; "model.generate"; "tool.invoke"]
let labels event = [
  attr "code" (known event.code codes "EXECUTION_INTERNAL");
  attr "category" (known event.category categories "internal");
  attr "operation" (known event.operation operations "run.execute")]
let envelope kind values =
  Object [("resource" ^ kind, Array [Object [
    ("resource", Object [("attributes", Array [attr "service.name" "praxo-core"])]);
    ("scope" ^ kind, Array [Object [
      ("scope", Object [("name", str "praxo.lifecycle-v1")]);
      ((if kind = "Spans" then "spans" else "metrics"), Array values)]])]])]
let metric name event value histogram =
  let point = [
    ("attributes", Array (labels event)); ("timeUnixNano", nanos event.at)] in
  let data = if histogram then
    Object [("aggregationTemporality", Number 1.);
      ("dataPoints", Array [Object (point @ [
        ("count", str "1"); ("sum", Number value);
        ("bucketCounts", Array [str "1"]); ("explicitBounds", Array [])])])]
  else Object [("aggregationTemporality", Number 1.); ("isMonotonic", Bool true);
    ("dataPoints", Array [Object (point @ [("asInt", str "1")])])] in
  Object [("name", str name); ("unit", str (if histogram then "s" else "{execution}"));
    ((if histogram then "histogram" else "sum"), data)]
let observe adapter event =
  if not (List.mem event.name names) then () else
  if event.phase = "start" then begin
    if Hashtbl.length adapter.active >= adapter.capacity ||
       Hashtbl.mem adapter.active event.id then
      adapter.dropped <- adapter.dropped + 1
    else begin
      let trace, parent =
        match Hashtbl.find_opt adapter.active event.parent_id with
        | Some parent -> (parent.trace, parent.span)
        | None -> match adapter.remote with
          | Some (trace, parent, _, _) -> (trace, parent)
          | None -> (hex (), "") in
      Hashtbl.add adapter.active event.id {
        trace; span = String.sub (hex ()) 0 16; parent; started = event.at }
    end
  end else if event.phase = "end" then
    match Hashtbl.find_opt adapter.active event.id with
    | None -> ()
    | Some span ->
        Hashtbl.remove adapter.active event.id;
        let outcome = known event.outcome outcomes "unknown" in
        let attrs = [attr "praxo.execution.outcome" outcome] @ labels event in
        let attrs = if adapter.include_ids then attrs @
          List.filter_map (fun (key, value) ->
            if value = "" || String.length value > 128 then None
            else Some (attr key value))
            ["praxo.run.id", event.run_id; "praxo.action.id", event.action_id;
             "praxo.attempt.id", event.attempt_id] else attrs in
        let status = if outcome = "completed" then 1.
          else if List.mem outcome ["failed"; "timeout"; "cancelled"] then 2. else 0. in
        let fields = [
          ("traceId", str span.trace); ("spanId", str span.span);
          ("name", str event.name); ("kind", Number 1.);
          ("startTimeUnixNano", nanos span.started);
          ("endTimeUnixNano", nanos (max span.started event.at));
          ("attributes", Array attrs);
          ("status", Object [("code", Number status)])] in
        let fields = if span.parent = "" then fields else
          fields @ [("parentSpanId", str span.parent)] in
        let fields = if adapter.tracestate = "" then fields else
          fields @ [("traceState", str adapter.tracestate)] in
        let fields = if event.name <> "agent.run" then fields else
          fields @ [("links", Array adapter.links)] in
        enqueue adapter "/v1/traces" (envelope "Spans" [Object fields]);
        let metrics =
          if event.name = "agent.run" then [
            metric "praxo.execution.runs" event 1. false;
            metric "praxo.execution.run.duration" event
              (max 0. (event.at -. span.started)) true]
          else if List.mem event.name ["model.attempt"; "tool.attempt"] then
            [metric "praxo.execution.attempts" event 1. false] else [] in
        if metrics <> [] then enqueue adapter "/v1/metrics" (envelope "Metrics" metrics)
let flush ?(limit = 1024) adapter =
  if limit < 1 || limit > 65536 then invalid_arg "otlp: flush bound";
  if adapter.flushing then 0 else begin
    adapter.flushing <- true;
    Fun.protect ~finally:(fun () -> adapter.flushing <- false) (fun () ->
      let rec loop count =
        if count >= limit || Queue.is_empty adapter.queue then count else
        let path, payload = Queue.peek adapter.queue in
        match adapter.transport path payload with
        | () -> ignore (Queue.take adapter.queue); loop (count + 1)
        | exception _ -> count
      in loop 0)
  end
