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

type entry = {
  entry_path : string list;
  timed_out : bool;
  mutable attempted : bool;
  close_fn : cleanup_ctx -> unit;
}

type lifetime = {
  clock : unit -> float;
  open_timeout : float;
  cleanup_timeout : float;
  cancelled_flag : unit -> bool;
  mutable released : bool;
  mutable entries : entry list;
  mutable cached_diags : diagnostic list;
}

let cleanup_failed = "CONFIG_CLEANUP_FAILED"
let cleanup_incomplete = "CONFIG_CLEANUP_INCOMPLETE"
let cleanup_message = "candidate resource cleanup did not complete successfully"

let is_finite_positive value =
  classify_float value <> FP_nan && classify_float value <> FP_infinite && value > 0.0

let create_lifetime ?(clock = Unix.gettimeofday) ?(open_timeout = 5.0)
    ?(cleanup_timeout = 1.0) ?(cancelled = fun () -> false) () =
  if not (is_finite_positive open_timeout && is_finite_positive cleanup_timeout) then
    Error "invalid candidate timeout bound"
  else
    Ok {
      clock; open_timeout; cleanup_timeout;
      cancelled_flag = cancelled;
      released = false;
      entries = [];
      cached_diags = [];
    }

let is_cancelled lifetime =
  try lifetime.cancelled_flag () with _ -> true

let make_cleanup_ctx lifetime timeout =
  let deadline = lifetime.clock () +. timeout in
  let expired () = lifetime.clock () >= deadline in
  {
    remaining = (fun () -> max 0.0 (deadline -. lifetime.clock ()));
    expired;
    cancelled = (fun () -> is_cancelled lifetime);
    check = (fun () -> if expired () || is_cancelled lifetime then raise Cleanup_timeout);
  }

let add_entry lifetime path ~timed_out close_fn =
  lifetime.entries <- { entry_path = path; timed_out; attempted = false; close_fn } :: lifetime.entries

let own lifetime path close_fn =
  if lifetime.released then invalid_arg "candidate cleanup has already started";
  add_entry lifetime path ~timed_out:false close_fn

let close_failure_kind message =
  let lowered = String.lowercase_ascii message in
  let contains needle = Praxo_contract04_json.contains_substring lowered needle in
  if contains "timeout" || contains "timed out" || contains "deadline"
     || contains "cancel" || contains "incomplete"
  then `Incomplete else `Failed

let run_closer lifetime timed_out path close_fn =
  let ctx = make_cleanup_ctx lifetime lifetime.cleanup_timeout in
  let kind =
    try
      close_fn ctx;
      if timed_out || ctx.expired () || is_cancelled lifetime then `Incomplete else `Ok
    with
    | Cleanup_timeout -> `Incomplete
    | Cleanup_incomplete message ->
        if close_failure_kind message = `Incomplete then `Incomplete else `Failed
    | Cleanup_failure _ -> `Failed
    | exn ->
        if close_failure_kind (Printexc.to_string exn) = `Incomplete then `Incomplete else `Failed
  in
  match kind with
  | `Ok -> []
  | `Incomplete ->
      [Praxo_contract04_diag.make ~path "binding" cleanup_incomplete cleanup_message]
  | `Failed ->
      [Praxo_contract04_diag.make ~path "binding" cleanup_failed cleanup_message]

let open_transport lifetime path open_fn =
  let failed message =
    Error (Praxo_contract04_diag.make ~path "binding" "CONFIG_BINDING_UNRESOLVED" message)
  in
  if lifetime.released || is_cancelled lifetime then
    failed "candidate preparation was canceled"
  else begin
    let started = lifetime.clock () in
    let timed_out () =
      lifetime.clock () -. started > lifetime.open_timeout || is_cancelled lifetime
    in
    let accept (transport : transport) force_timeout =
      match transport.close_fn with
      | None -> failed "candidate MCP transport preparation failed"
      | Some close_fn ->
          if force_timeout || timed_out () then begin
            add_entry lifetime path ~timed_out:true close_fn;
            failed "candidate MCP transport preparation timed out"
          end else begin
            add_entry lifetime path ~timed_out:false close_fn;
            Ok transport
          end
    in
    try
      match open_fn () with
      | None -> failed "candidate MCP transport preparation failed"
      | Some transport -> accept transport false
    with
    | Open_pending poll ->
        begin
          try
            match poll () with
            | Some transport -> accept transport true
            | None -> failed "candidate MCP transport preparation timed out"
          with _ -> failed "candidate MCP transport preparation timed out"
        end
    | Partial_open (transport : transport) ->
        begin
          match transport.close_fn with
          | Some close_fn -> add_entry lifetime path ~timed_out:false close_fn
          | None -> ()
        end;
        failed "candidate MCP transport preparation failed"
    | _ -> failed "candidate MCP transport preparation failed"
  end

let release lifetime =
  if lifetime.released then
    List.map (fun diagnostic -> diagnostic) lifetime.cached_diags
  else begin
    lifetime.released <- true;
    let diagnostics = ref [] in
    List.iter (fun entry ->
      if not entry.attempted then begin
        entry.attempted <- true;
        let found = run_closer lifetime entry.timed_out entry.entry_path entry.close_fn in
        diagnostics := List.rev_append found !diagnostics
      end
    ) lifetime.entries;
    lifetime.cached_diags <- List.rev !diagnostics;
    List.map (fun diagnostic -> diagnostic) lifetime.cached_diags
  end
