open Praxo_core
open Praxo_candidate_support

include Praxo_candidate_contract

let candidate_version = "0.19.0"
let target_spec_version = "0.3.0"
let released_spec_version = "0.3.0"

type model_middleware = model -> model
type tool_middleware = tool_invocation -> tool_invocation
type tool_result_observer = tool_invocation -> json -> exn option -> unit
type cleanup = run_result option -> exn option -> unit

type options = {
  base : agent_options;
  scope : string list option;
  allow_no_policy : bool;
  allow_all_tools : bool;
  tool_middleware : tool_middleware list;
  model_middleware : model_middleware list;
  on_tool_result : tool_result_observer option;
  cancellation : (unit -> bool) option;
  cleanups : cleanup list;
}

let options model = {
  base = agent_options model;
  scope = None;
  allow_no_policy = false;
  allow_all_tools = false;
  tool_middleware = [];
  model_middleware = [];
  on_tool_result = None;
  cancellation = None;
  cleanups = [];
}

let all_registered_tools candidate = {
  candidate with
  scope = Some (List.map (fun tool -> tool.tool_name) candidate.base.agent_tools);
}

let allow_without_policy candidate = { candidate with allow_no_policy = true }
let allow_all_registered_tools candidate = { candidate with allow_all_tools = true }

let copy_limit = function
  | None -> None
  | Some limit -> Some {
      model_limit = limit.model_limit;
      tool_limit = limit.tool_limit;
      models_called = 0;
      tools_called = 0;
    }

let copy_structured = function
  | None -> None
  | Some config -> Some {
      output_schema = config.output_schema;
      max_repairs = config.max_repairs;
      repairer = config.repairer;
    }

let bind_tools scope tools =
  let in_scope name = List.mem name scope in
  let rec collect seen = function
    | [] -> []
    | tool :: rest ->
        if not (in_scope tool.tool_name) || List.mem tool.tool_name seen then
          collect seen rest
        else
          tool :: collect (tool.tool_name :: seen) rest
  in
  List.sort (fun left right -> compare left.tool_name right.tool_name)
    (collect [] tools)

let snapshot candidate =
  let base = candidate.base in
  if base.agent_policy = None && base.agent_action_policy = None &&
     (not candidate.allow_no_policy || base.agent_require_policy) then
    raise_core "AGENT_POLICY_REQUIRED" "candidate: policy required";
  (match candidate.scope with
   | None ->
       if not candidate.allow_all_tools || base.agent_require_tool_scope then
         raise_core "AGENT_TOOL_SCOPE_REQUIRED" "candidate: tool scope required"
   | Some _ -> ());
  if candidate.allow_all_tools && candidate.scope <> None then
    raise_core "AGENT_INVALID_OPTIONS" "candidate: scope conflicts with all-tools opt-out";
  (match candidate.scope with
   | Some names ->
       List.iter (fun name ->
         if name = "" then
           raise_core "AGENT_INVALID_OPTIONS" "candidate: scope names must be nonempty") names
   | None -> ());
  let scope = match candidate.scope with
    | Some names -> names
    | None -> List.map (fun tool -> tool.tool_name) base.agent_tools
  in
  let effective = {
    base with
    agent_tools = bind_tools scope base.agent_tools;
    agent_allowed_tools = scope;
    agent_tool_selection = base.agent_tool_selection;
    agent_interrupt_on = List.map (fun name -> name) base.agent_interrupt_on;
    agent_call_limit = copy_limit base.agent_call_limit;
    agent_structured_output = copy_structured base.agent_structured_output;
    agent_system_prompt = base.agent_system_prompt;
  } in
  (effective, scope)

let projection_json failure =
  Object [
    ("code", String failure.failure_code);
    ("category", String failure.failure_category);
    ("operation", String failure.failure_operation);
  ]

let redact_message message = {
  message with
  message_content = pii_redact message.message_content;
  message_blocks = List.map (fun block ->
    { block with block_text = Option.map pii_redact block.block_text }) message.message_blocks;
  message_calls = List.map (fun call ->
    { call with invocation_arguments = redact_value call.invocation_arguments })
    message.message_calls;
}

let check_deadline () =
  if deadline_expired () then
    raise_core "AGENT_DEADLINE_EXCEEDED" "agent: execution deadline exceeded"

let execute candidate effective scope session prompt =
  let max_steps = if effective.agent_max_steps > 0 then effective.agent_max_steps else 8 in
  let max_tokens = effective.agent_max_tokens in
  let model =
    List.fold_right (fun wrap current -> wrap current)
      candidate.model_middleware effective.agent_model
  in
  let tools = effective.agent_tools in
  let call_limit = effective.agent_call_limit in
  let on_delta = effective.agent_on_delta in
  let on_stream = effective.agent_on_stream in
  let events = effective.agent_events in
  let action_policy = effective.agent_action_policy in
  let policy = effective.agent_policy in
  let on_interrupt_decision = effective.agent_on_interrupt_decision in
  let on_interrupt = effective.agent_on_interrupt in
  let structured = effective.agent_structured_output in
  (match call_limit with
   | Some limit -> limit.models_called <- 0; limit.tools_called <- 0
   | None -> ());
  let run_id = "run-" ^ string_of_int (int_of_float (Sys.time ())) in
  let messages = ref session.session_messages in
  if effective.agent_system_prompt <> "" then
    messages := text_message "system" effective.agent_system_prompt :: !messages;
  messages := !messages @ [text_message "user" prompt];
  let primary = ref None in
  let terminal = ref false in
  let record_primary error = if !primary = None then primary := Some error in
  let cancelled () =
    match candidate.cancellation with
    | None -> false
    | Some predicate -> (try predicate () with _ -> false)
  in
  let emit_event event_type data =
    match events with
    | Some sink -> Boundary.call "sink.emit" (fun () ->
        sink (event_make event_type session.session_id (Some run_id) data))
    | None -> ()
  in
  let emit_stream kind step data =
    match on_stream with
    | None -> ()
    | Some handler ->
        let part = make_stream_part run_id session.session_id kind step data in
        Boundary.call "stream.deliver" (fun () -> handler part)
  in
  let emit_failed error =
    if not !terminal then begin
      terminal := true;
      let failure = Boundary.project error in
      if failure.failure_code = "AGENT_CANCELLED" then
        (try
           emit_stream "values" 0 (Object [
             ("status", String "cancelled");
             ("reason", String "AGENT_CANCELLED")])
         with projection_error ->
           ignore (attach_secondary error (unwrap_error projection_error)));
      try emit_event "run.failed" (projection_json failure)
      with reporting_error ->
        ignore (attach_secondary error (unwrap_error reporting_error))
    end
  in
  let apply_decision kind tool_name arguments hook =
    let result = hook (agent_action_make kind session.session_id tool_name arguments) in
    if not result.decision_allowed then
      raise_core "AGENT_POLICY_DENIED"
        ("agent: " ^ kind ^ " denied" ^
           (if result.decision_reason <> "" then ": " ^ result.decision_reason else ""))
  in
  let authorize_action kind tool_name arguments =
    Boundary.call "policy.authorize" (fun () ->
      match action_policy with
      | Some hook -> apply_decision kind tool_name arguments hook
      | None ->
          match policy with
          | Some allowed ->
              if not (allowed kind) then
                raise_core "AGENT_POLICY_DENIED" ("agent: " ^ kind ^ " denied")
          | None -> ())
  in
  let authorize kind = authorize_action kind "" Null in
  let apply_interrupt call =
    Boundary.call "approval.decide" (fun () ->
      if not (List.mem call.invocation_name effective.agent_interrupt_on) then
        (call, None)
      else begin
        if on_interrupt_decision = None && on_interrupt = None then
          raise_core "AGENT_INTERRUPT_UNHANDLED"
            ("agent: approval handler not configured: " ^ call.invocation_name);
        emit_event "tool.interrupt" (Object [
          ("name", String call.invocation_name);
          ("arguments", call.invocation_arguments)]);
        let interrupt = interrupt_make run_id session.session_id call in
        match on_interrupt_decision with
        | Some handler ->
            let decision = handler interrupt in
            if decision.interrupt_action = interrupt_approve then (call, None)
            else if decision.interrupt_action = interrupt_edit then
              (match decision.interrupt_arguments with
               | None ->
                   raise_core "AGENT_INTERRUPT_DECISION_INVALID" "agent: edit requires arguments"
               | Some arguments ->
                   ({ call with invocation_arguments = arguments }, None))
            else if decision.interrupt_action = interrupt_reject then
              raise_core "AGENT_APPROVAL_DENIED"
                ("agent: tool call denied by approval: " ^ call.invocation_name ^
                   ": " ^ decision.interrupt_reason)
            else if decision.interrupt_action = interrupt_respond then
              (call, Some decision.interrupt_response)
            else
              raise_core "AGENT_INTERRUPT_DECISION_INVALID"
                ("agent: invalid interrupt decision: " ^ decision.interrupt_action)
        | None ->
            let approved =
              match on_interrupt with
              | Some approval -> Boundary.call "hook.invoke" (fun () -> approval interrupt)
              | None -> false
            in
            if not approved then
              raise_core "AGENT_APPROVAL_DENIED"
                ("agent: tool call denied by approval: " ^ call.invocation_name);
            (call, None)
      end)
  in
  let validate_response response =
    if response.response_message.message_role = "" then
      raise_core "MODEL_RESPONSE" "invalid model response";
    response
  in
  let rewrite_call call =
    List.fold_left (fun current middleware -> middleware current) call
      candidate.tool_middleware
  in
  let prepare_call call =
    let rewritten = rewrite_call call in
    let rewritten_name = rewritten.invocation_name in
    let rewritten_arguments = rewritten.invocation_arguments in
    if not (List.mem rewritten_name scope) then
      raise_core "AGENT_TOOL_NOT_ALLOWED"
        ("agent: tool " ^ rewritten_name ^ " is not allowed");
    (match effective.agent_tool_selection with
     | None -> ()
     | Some selection -> check_tool_selected selection rewritten_name);
    authorize_action "tool.invoke" rewritten_name rewritten_arguments;
    let active, interrupt_response = apply_interrupt rewritten in
    match interrupt_response with
    | Some _ -> (rewritten, active, interrupt_response, None)
    | None ->
        if not (List.mem active.invocation_name scope) then
          raise_core "AGENT_TOOL_NOT_ALLOWED"
            ("agent: tool " ^ active.invocation_name ^ " is not allowed");
        if active.invocation_name <> rewritten_name ||
           not (json_equal active.invocation_arguments rewritten_arguments) then
          authorize_action "tool.invoke" active.invocation_name
            active.invocation_arguments;
        match find_tool tools active.invocation_name with
        | None ->
            raise_core "TOOL_NOT_FOUND"
              ("tool not found: " ^ active.invocation_name)
        | Some tool -> (rewritten, active, None, Some tool)
  in
  let result = ref None in
  (try
     check_deadline ();
     emit_stream "values" 0 (Object [
       ("prompt", String prompt);
       ("messages", Number (float_of_int (List.length !messages)))]);
     emit_event "run.started" Null;
     let total = ref (usage_make 0 0) in
     let step = ref 0 in
     while !result = None do
       check_deadline ();
       if !step >= max_steps then
         raise_core "AGENT_MAX_STEPS" "maximum steps exceeded";
       if cancelled () then
         raise_core "AGENT_CANCELLED" "candidate: cancelled";
       incr step;
       authorize "model.generate";
       let specs =
         let specs = List.map tool_spec tools in
         let specs =
           List.sort (fun left right -> compare left.spec_name right.spec_name) specs in
         match effective.agent_tool_selection with
         | None -> specs
         | Some selection -> select_tools selection specs
       in
       (match call_limit with Some limit -> call_limit_model limit | None -> ());
       let request_messages =
         if effective.agent_pii then List.map redact_message !messages
         else !messages
       in
       let request = request_make request_messages specs in
       check_deadline ();
       let response =
         match on_delta with
         | Some handler ->
             let deliver delta =
               Boundary.call "stream.deliver" (fun () -> handler delta) in
             (match model.generate_stream with
              | Some stream ->
                  Boundary.call "model.stream" (fun () ->
                    validate_response (stream request deliver))
              | None ->
                  Boundary.call "model.stream" (fun () ->
                    raise_core "MODEL_OPERATION_UNSUPPORTED"
                      "streaming unsupported"))
         | None ->
             Boundary.call "model.generate" (fun () ->
               validate_response (model.generate request))
       in
       check_deadline ();
       emit_stream "messages" !step (message_wire response.response_message);
       total := usage_add !total response.response_usage;
       if max_tokens > 0 &&
          (!total).input_tokens + (!total).output_tokens > max_tokens then
         raise_core "AGENT_MAX_TOKENS" "token budget exceeded";
       if response.response_message.message_calls = [] then begin
         messages := !messages @ [response.response_message];
         let output =
           match structured with
           | None -> response.response_message.message_content
           | Some config ->
               let value, code =
                 structured_apply config
                   response.response_message.message_content in
               (match value with
                | Some text -> text
                | None -> raise_core code "structured output failed")
         in
         result := Some (run_result_make run_id output !step !total)
       end else begin
         let prepared = List.map prepare_call
             response.response_message.message_calls in
         let final_calls = List.map (fun (_, active, _, _) -> active) prepared in
         messages := !messages @
           [{ response.response_message with message_calls = final_calls }];
         (match call_limit with
          | Some limit when limit.tool_limit > 0 ->
              let executable = List.fold_left (fun count (_, _, response, _) ->
                if response = None then count + 1 else count) 0 prepared in
              if limit.tools_called + executable > limit.tool_limit then
                raise_core "AGENT_TOOL_CALL_LIMIT" "tool call limit"
          | _ -> ());
         let batch_primary = ref None in
         let batch_stream kind step data =
           try emit_stream kind step data
           with error ->
             match !batch_primary with
             | Some earlier -> raise earlier
             | None -> raise error
         in
         let update_data active = Object [
           ("messages", Number (float_of_int (List.length !messages)));
           ("tool", String active.invocation_name);
         ] in
         List.iter (fun (_, active, interrupt_response, tool) ->
           match interrupt_response, tool with
           | None, Some _ ->
               emit_event "tool.call" (Object [
                 ("name", String active.invocation_name);
                 ("arguments", active.invocation_arguments)]);
               batch_stream "tasks" !step (Object [
                 ("status", String "start");
                 ("name", String active.invocation_name);
                 ("arguments", active.invocation_arguments)])
           | _ -> ()) prepared;
         let observe active value error =
           match candidate.on_tool_result with
           | None -> ()
           | Some observer ->
               (try Boundary.call "hook.invoke" (fun () ->
                      observer active value error)
                with observer_error ->
                  if !batch_primary = None &&
                     (match error with None -> true | Some _ -> false) then
                    batch_primary :=
                      Some (Boundary.at "hook.invoke" observer_error))
         in
         List.iter (fun (_, active, interrupt_response, tool) ->
           match interrupt_response, tool with
           | Some text, _ ->
               let value = String text in
               messages := !messages @
                 [tool_message (encode_json value) active.invocation_id];
               observe active value None;
               batch_stream "updates" !step (update_data active)
           | None, Some tool ->
               check_deadline ();
               (match call_limit with
                | Some limit -> limit.tools_called <- limit.tools_called + 1
                | None -> ());
               let tool_call_outcome =
                 try
                   Ok (Boundary.call "tool.invoke" (fun () ->
                         tool.tool_invoke active.invocation_arguments))
                 with error -> Error error
               in
               check_deadline ();
               (match tool_call_outcome with
                | Error error ->
                    let classified = Boundary.at "tool.invoke" error in
                    batch_stream "tasks" !step (Object [
                      ("status", String "end");
                      ("name", String active.invocation_name);
                      ("result", Null);
                      ("error", String (candidate_error_message error))]);
                    observe active Null (Some classified);
                    if !batch_primary = None then
                      batch_primary := Some classified
                | Ok raw ->
                    batch_stream "tasks" !step (Object [
                      ("status", String "end");
                      ("name", String active.invocation_name);
                      ("result", raw)]);
                    let redacted =
                      if effective.agent_pii then redact_value raw else raw in
                    (match (try
                              Ok (Boundary.call "tool.result" (fun () ->
                                    encode_json redacted))
                            with error -> Error error) with
                     | Error error ->
                         let classified = Boundary.at "tool.result" error in
                         if !batch_primary = None then
                           batch_primary := Some classified;
                         observe active raw (Some classified)
                     | Ok encoded ->
                         messages := !messages @
                           [tool_message encoded active.invocation_id];
                         observe active raw None;
                         batch_stream "updates" !step (update_data active)))
           | None, None ->
               raise_core "INTERNAL" "agent: prepared tool is missing"
         ) prepared;
         (match !batch_primary with Some error -> raise error | None -> ())
       end
     done
   with error ->
     let final_error =
       if deadline_expired () then
         match error with
         | Core_error ("AGENT_DEADLINE_EXCEEDED", _) -> error
         | Execution_failure { failure_code = "AGENT_DEADLINE_EXCEEDED"; _ } -> error
         | _ ->
             let mapped = Core_error ("AGENT_DEADLINE_EXCEEDED",
               "agent: execution deadline exceeded") in
             attach_secondary mapped (unwrap_error error)
       else error
     in
     record_primary final_error);
  List.iter (fun cleanup ->
    try cleanup !result !primary with cleanup_error ->
      match !primary with
      | Some error -> ignore (attach_secondary error cleanup_error)
      | None -> record_primary (Boundary.at "run.cleanup" cleanup_error))
    candidate.cleanups;
  (match !primary with
   | Some error -> emit_failed error
   | None ->
       (try check_deadline () with error -> record_primary error);
       (match !primary with
        | Some error -> emit_failed error
        | None ->
            if cancelled () then begin
              record_primary
                (Boundary.at "run.execute"
                   (Core_error ("AGENT_CANCELLED", "candidate: cancelled")));
              (match !primary with Some error -> emit_failed error | None -> ())
            end else begin
              (match !result with
               | Some value ->
                   (try
                      emit_stream "checkpoint" value.result_steps
                        (run_result_stream_data value)
                    with error -> record_primary error)
               | None -> ());
              (match !primary with
               | Some error -> emit_failed error
               | None ->
                   terminal := true;
                   (try emit_event "run.completed" Null
                    with error -> record_primary error))
            end));
  let final_error =
    match !primary with
    | Some error -> Some error
    | None ->
        match !result with
        | Some _ -> None
        | None ->
            Some (Boundary.at "run.execute"
              (Core_error ("EXECUTION_INTERNAL", "candidate: no result")))
  in
  match final_error with
  | Some error ->
      let state, reason =
        match error with
        | Execution_failure { failure_code = "AGENT_CANCELLED"; _ }
        | Core_error ("AGENT_CANCELLED", _) -> ("cancelled", "AGENT_CANCELLED")
        | _ -> ("failed", (Boundary.project error).failure_code)
      in
      (try
         record_run_outcome effective.agent_outcome_ledger run_id
           session.session_id state reason
       with ledger_error ->
         ignore (attach_secondary error ledger_error));
      raise error
  | None ->
      (match !result with
       | Some value ->
           (try
              record_run_outcome effective.agent_outcome_ledger run_id
                session.session_id "succeeded" "OK"
            with ledger_error ->
              ignore (attach_result_secondary value ledger_error));
           value
       | None ->
           raise (Boundary.at "run.execute"
             (Core_error ("EXECUTION_INTERNAL", "candidate: no result"))))

let run candidate session prompt =
  (match candidate.base.agent_deadline with
   | Some timeout when timeout <= 0.0 ->
       raise (Boundary.at "run.execute"
         (Core_error ("AGENT_DEADLINE_EXCEEDED",
           "agent: execution deadline exceeded")))
   | _ -> ());
  Boundary.call "run.execute" (fun () ->
    let effective, scope =
      Boundary.call "run.validate" (fun () -> snapshot candidate) in
    match effective.agent_deadline with
    | Some timeout ->
        with_deadline_context timeout (fun () ->
          execute candidate effective scope session prompt)
    | None -> execute candidate effective scope session prompt)

let run_stream candidate session prompt on_delta =
  let candidate = {
    candidate with
    base = { candidate.base with agent_on_delta = Some on_delta };
  } in
  run candidate session prompt
