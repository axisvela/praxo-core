open Praxo_types

type event = {
  phase : string; name : string; id : string; parent_id : string;
  run_id : string; action_id : string; attempt_id : string;
  at : float; duration : float; outcome : string;
  code : string; category : string; operation : string;
}
type observer = event -> unit
type scope = {
  initial : event;
  observer : observer option;
  mutable closed : bool;
}
let observer_state : observer option ref = ref None
let context : scope option ref = ref None
let provider_owned = ref false
let error_mapper = ref (fun error -> error)
let with_error_mapper mapper thunk =
  let previous = !error_mapper in
  error_mapper := mapper;
  Fun.protect ~finally:(fun () -> error_mapper := previous) thunk
let random = Random.State.make_self_init ()
let uuid () =
  let bytes = Bytes.init 16 (fun _ -> Char.chr (Random.State.int random 256)) in
  Bytes.set bytes 6 (Char.chr ((Char.code (Bytes.get bytes 6) land 15) lor 64));
  Bytes.set bytes 8 (Char.chr ((Char.code (Bytes.get bytes 8) land 63) lor 128));
  let hex = String.concat "" (List.init 16 (fun i ->
    Printf.sprintf "%02x" (Char.code (Bytes.get bytes i)))) in
  String.sub hex 0 8 ^ "-" ^ String.sub hex 8 4 ^ "-" ^ String.sub hex 12 4 ^
  "-" ^ String.sub hex 16 4 ^ "-" ^ String.sub hex 20 12
let with_observer observer thunk =
  let previous = !observer_state in
  observer_state := Some observer;
  Fun.protect ~finally:(fun () -> observer_state := previous) thunk
let notify observer event =
  match observer with None -> () | Some callback -> (try callback event with _ -> ())
let operation = function
  | "agent.run" -> "run.execute"
  | "policy.evaluate" -> "policy.authorize"
  | "model.generate" | "model.attempt" -> "model.generate"
  | "tool.invoke" | "tool.attempt" -> "tool.invoke"
  | _ -> invalid_arg "observation: unsupported lifecycle span"
let start ?(run_id = "") name =
  let id = uuid () in
  let parent = Option.map (fun scope -> scope.initial) !context in
  let run_id = if run_id <> "" then run_id else
    match parent with Some p -> p.run_id | None -> id in
  let action_id =
    if name = "model.generate" || name = "tool.invoke" then id else
    match parent with Some p -> p.action_id | None -> "" in
  let attempt_id =
    if name = "model.attempt" || name = "tool.attempt" then id else "" in
  let initial = {
    phase = "start"; name; id;
    parent_id = (match parent with Some p -> p.id | None -> "");
    run_id; action_id; attempt_id; at = Unix.gettimeofday (); duration = 0.;
    outcome = ""; code = ""; category = ""; operation = operation name;
  } in
  let scope = { initial; observer = !observer_state; closed = false } in
  notify scope.observer initial;
  scope
let within scope thunk =
  let previous = !context in
  context := Some scope;
  Fun.protect ~finally:(fun () -> context := previous) thunk
let bounded_error = function
  | Core_error ("AGENT_CANCELLED", _) -> ("cancelled", "AGENT_CANCELLED", "cancellation")
  | Core_error ("AGENT_DEADLINE_EXCEEDED", _) -> ("timeout", "AGENT_DEADLINE_EXCEEDED", "timeout")
  | Core_error ("AGENT_POLICY_DENIED", _)
  | Core_error ("AGENT_TOOL_NOT_ALLOWED", _)
  | Core_error ("AGENT_APPROVAL_DENIED", _) -> ("policy-denied", "AGENT_POLICY_DENIED", "policy")
  | Core_error ("PROVIDER_HTTP", _) -> ("failed", "PROVIDER_HTTP", "provider")
  | Core_error ("TOOL_NOT_FOUND", _) -> ("failed", "TOOL_NOT_FOUND", "tool")
  | _ -> ("failed", "EXECUTION_INTERNAL", "internal")
let finish ?error scope =
  if not scope.closed then begin
    scope.closed <- true;
    let outcome, code, category = match error with
      | None -> ("completed", "OK", "")
      | Some error -> bounded_error (try !error_mapper error with _ -> error) in
    let at = Unix.gettimeofday () in
    notify scope.observer { scope.initial with phase = "end"; at;
      duration = max 0. (at -. scope.initial.at); outcome; code; category }
  end
let protect ?run_id name thunk =
  let scope = start ?run_id name in
  within scope (fun () ->
    match thunk () with
    | value -> finish scope; value
    | exception error ->
        let trace = Printexc.get_raw_backtrace () in
        finish ~error scope; Printexc.raise_with_backtrace error trace)
let attempt name thunk =
  if name = "model.attempt" && !provider_owned then thunk ()
  else protect name thunk
let provider_retry ~max_attempts ~retry thunk =
  if max_attempts < 1 || max_attempts > 100 then invalid_arg "observation: retry bound";
  let previous = !provider_owned in
  provider_owned := true;
  Fun.protect ~finally:(fun () -> provider_owned := previous) (fun () ->
    let rec loop count =
      match protect "model.attempt" thunk with
      | value -> value
      | exception error ->
          if count < max_attempts && retry error then loop (count + 1)
          else raise error
    in loop 1)
