open Praxo_types
open Praxo_json
open Praxo_message
open Praxo_runtime
open Praxo_middleware
let agent_options model = {
  agent_model = model;
  agent_tools = [];
  agent_tool_selection = None;
  agent_pii = false;
  agent_structured_output = None;
  agent_call_limit = None;
  agent_events = None;
  agent_system_prompt = "";
  agent_max_steps = 8;
  agent_max_tokens = 0;
  agent_session_id = "s1";
  agent_policy = None;
  agent_action_policy = None;
  agent_allowed_tools = [];
  agent_interrupt_on = [];
  agent_on_interrupt_decision = None;
  agent_on_interrupt = None;
  agent_on_delta = None;
  agent_on_stream = None;
  agent_require_policy = false;
  agent_require_tool_scope = false;
  agent_deadline = None;
  agent_outcome_ledger = None;
}

let tool_make ?parameters ?risk name description invoke = {
  tool_name = name;
  tool_description = description;
  tool_parameters = parameters;
  tool_risk = risk;
  tool_invoke = invoke;
}

let tool_spec tool =
  tool_spec_make ?parameters:tool.tool_parameters ?risk:tool.tool_risk
    tool.tool_name tool.tool_description

let find_tool tools name =
  let rec loop = function
    | [] -> None
    | tool :: rest -> if tool.tool_name = name then Some tool else loop rest
  in
  loop tools

let redact_message message = {
  message with
  message_content = pii_redact message.message_content;
  message_blocks = List.map (fun block ->
    { block with block_text = Option.map pii_redact block.block_text }) message.message_blocks;
  message_calls = List.map (fun call ->
    { call with invocation_arguments = redact_value call.invocation_arguments }) message.message_calls;
}

let agent_error_message error =
  match error with
  | Core_error (_, message) -> message
  | _ -> Printexc.to_string error

let stream_timestamp () =
  format_harmovela_timestamp
    (int_of_float (Unix.gettimeofday () *. 1_000_000_000.))

let make_stream_part run_id session_id kind step data = {
  part_run_id = run_id;
  part_session_id = session_id;
  part_kind = kind;
  part_step = step;
  part_data = data;
  part_at = stream_timestamp ();
}

let emit_agent_stream options run_id session_id kind step data =
  match options.agent_on_stream with
  | None -> ()
  | Some handler -> handler (make_stream_part run_id session_id kind step data)

let run_result_stream_data result =
  Object [
    ("run_id", String result.result_run_id);
    ("output", String result.result_output);
    ("steps", Number (float_of_int result.result_steps));
    ("usage", Object [
      ("input_tokens", Number (float_of_int result.result_usage.input_tokens));
      ("output_tokens", Number (float_of_int result.result_usage.output_tokens));
    ]);
  ]

let check_deadline () =
  if deadline_expired () then
    raise_core "AGENT_DEADLINE_EXCEEDED" "agent: execution deadline exceeded"

let run_agent_impl options session prompt =
  if options.agent_require_policy &&
     options.agent_policy = None && options.agent_action_policy = None then
    raise_core "AGENT_INVALID_OPTIONS" "agent: require policy: policy is required";
  if options.agent_require_tool_scope && options.agent_allowed_tools = [] then
    raise_core "AGENT_INVALID_OPTIONS" "agent: require tool scope: allowed_tools must not be empty";
  let max_steps = if options.agent_max_steps > 0 then options.agent_max_steps else 8 in
  let max_tokens = options.agent_max_tokens in
  (match options.agent_call_limit with
   | Some limit -> limit.models_called <- 0; limit.tools_called <- 0
   | None -> ());
  let run_id = new_run_id () in
  let correlation = run_correlation run_id session.session_id in
  with_execution_correlation correlation (fun () ->
  Praxo_observation.protect ~run_id "agent.run" (fun () ->
  let pending = ref [] in
  try
  let emit_stream kind step data =
    emit_agent_stream options run_id session.session_id kind step data
  in
  let messages = ref session.session_messages in
  if options.agent_system_prompt <> "" then
    messages := text_message "system" options.agent_system_prompt :: !messages;
  messages := !messages @ [text_message "user" prompt];
  let emit_event event_type data =
    match options.agent_events with
    | Some sink -> sink (event_make event_type session.session_id (Some run_id) data)
    | None -> ()
  in
  let emit_failed message =
    emit_event "run.failed" (Object [("error", String message)])
  in
  let policy_exception error =
    match error with
    | Core_error (code, _) when
        List.mem code
          ["POLICY_ERROR"; "AGENT_POLICY_FAILED"; "AGENT_POLICY_DENIED";
           "AGENT_CANCELLED"; "AGENT_DEADLINE_EXCEEDED"] ->
        error
    | _ -> Core_error ("POLICY_ERROR", "agent: policy backend failed")
  in
  let apply_decision kind tool_name arguments policy =
    let result =
      try policy (agent_action_make kind session.session_id tool_name arguments)
      with error -> raise (policy_exception error)
    in
    if not result.decision_allowed then
      raise_core "AGENT_POLICY_DENIED"
        ("agent: " ^ kind ^ " denied" ^
           (if result.decision_reason <> "" then ": " ^ result.decision_reason else ""))
  in
  let authorize_action kind tool_name arguments =
    Praxo_observation.protect "policy.evaluate" (fun () ->
    match options.agent_action_policy with
    | Some policy -> apply_decision kind tool_name arguments policy
    | None ->
        match options.agent_policy with
        | None -> ()
        | Some policy ->
            let allowed =
              try policy kind with error -> raise (policy_exception error)
            in
            if not allowed then
               raise_core "AGENT_POLICY_DENIED" ("agent: " ^ kind ^ " denied"))
  in
  let authorize kind = authorize_action kind "" Null in
  let apply_interrupt call =
    if not (List.mem call.invocation_name options.agent_interrupt_on) then
      (call, None)
    else begin
      if options.agent_on_interrupt_decision = None && options.agent_on_interrupt = None then
        raise_core "AGENT_INTERRUPT_UNHANDLED"
          ("agent: approval handler not configured: " ^ call.invocation_name);
      emit_event "tool.interrupt" (Object [
        ("name", String call.invocation_name);
        ("arguments", call.invocation_arguments)]);
      let interrupt = interrupt_make run_id session.session_id call in
      match options.agent_on_interrupt_decision with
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
            match options.agent_on_interrupt with
            | Some approval -> approval interrupt
            | None -> false
          in
          if not approved then
            raise_core "AGENT_APPROVAL_DENIED"
              ("agent: tool call denied by approval: " ^ call.invocation_name);
          (call, None)
    end
  in
  try
    emit_stream "values" 0 (Object [
      ("prompt", String prompt);
      ("messages", Number (float_of_int (List.length !messages)))]);
    emit_event "run.started" Null;
    let total = ref (usage_make 0 0) in
    let step = ref 0 in
    let result = ref None in
    check_deadline ();
    while !result = None do
      if !step >= max_steps then raise_core "AGENT_MAX_STEPS" "maximum steps exceeded";
      check_deadline ();
      incr step;
      let action = Praxo_observation.start "model.generate" in
      let response = Praxo_observation.within action (fun () ->
      try
      authorize "model.generate";
      let specs =
        let specs = List.map tool_spec options.agent_tools in
        let specs =
          match options.agent_allowed_tools with
          | [] -> specs
          | allowed -> List.filter (fun spec -> List.mem spec.spec_name allowed) specs
        in
        match options.agent_tool_selection with
        | None -> specs
        | Some selection -> select_tools selection specs
      in
      (match options.agent_call_limit with Some limit -> call_limit_model limit | None -> ());
      check_deadline ();
      let request_messages = if options.agent_pii then List.map redact_message !messages else !messages in
      let response = Praxo_observation.attempt "model.attempt" (fun () ->
        match options.agent_on_delta with
        | Some on_delta ->
            (match options.agent_model.generate_stream with
             | Some stream -> stream (request_make request_messages specs) on_delta
             | None ->
                 let result = options.agent_model.generate (request_make request_messages specs) in
                 if result.response_message.message_content <> "" then
                   on_delta result.response_message.message_content;
                 result)
        | None -> options.agent_model.generate (request_make request_messages specs)
      ) in
      check_deadline ();
      Praxo_observation.finish action; response
      with error -> Praxo_observation.finish ~error action; raise error) in
      emit_stream "messages" !step (message_wire response.response_message);
      total := usage_add !total response.response_usage;
      if max_tokens > 0 && (!total).input_tokens + (!total).output_tokens > max_tokens then
        raise_core "AGENT_MAX_TOKENS" "token budget exceeded";
      messages := !messages @ [response.response_message];
      if response.response_message.message_calls = [] then begin
        let output =
          match options.agent_structured_output with
          | None -> response.response_message.message_content
          | Some config ->
              let value, code = structured_apply config response.response_message.message_content in
              (match value with
               | Some text -> text
               | None -> raise_core code "structured output failed")
        in
        let completed = run_result_make run_id output !step !total in
        emit_stream "checkpoint" completed.result_steps
          (run_result_stream_data completed);
        emit_event "run.completed" Null;
        (try record_run_outcome options.agent_outcome_ledger run_id
           session.session_id "succeeded" "OK"
         with ledger_error ->
           ignore (attach_result_secondary completed ledger_error));
        result := Some completed
      end else begin
        let prepared = List.map (fun call ->
          let action = Praxo_observation.start "tool.invoke" in
          pending := action :: !pending;
          Praxo_observation.within action (fun () ->
          try
          let original_name = call.invocation_name in
          let original_arguments = call.invocation_arguments in
          if options.agent_allowed_tools <> [] &&
             not (List.mem original_name options.agent_allowed_tools) then
            raise_core "AGENT_TOOL_NOT_ALLOWED"
              ("agent: tool " ^ original_name ^ " is not allowed");
          (match options.agent_tool_selection with
           | None -> ()
           | Some selection -> check_tool_selected selection original_name);
          authorize_action "tool.invoke" original_name original_arguments;
          let active, interrupt_response = apply_interrupt call in
          match interrupt_response with
          | Some text -> (action, active, Some text, None)
          | None ->
              if options.agent_allowed_tools <> [] &&
                 not (List.mem active.invocation_name options.agent_allowed_tools) then
                raise_core "AGENT_TOOL_NOT_ALLOWED"
                  ("agent: tool " ^ active.invocation_name ^ " is not allowed");
              if active.invocation_name <> original_name ||
                 not (json_equal active.invocation_arguments original_arguments) then
                authorize_action "tool.invoke" active.invocation_name active.invocation_arguments;
              match find_tool options.agent_tools active.invocation_name with
              | None -> raise_core "TOOL_NOT_FOUND" ("tool not found: " ^ active.invocation_name)
              | Some tool -> (action, active, None, Some tool)
          with error -> Praxo_observation.finish ~error action; raise error)
        ) response.response_message.message_calls in
        (match options.agent_call_limit with
         | Some limit when limit.tool_limit > 0 ->
              let executable = List.fold_left (fun count (_, _, response, _) ->
               if response = None then count + 1 else count) 0 prepared in
             if limit.tools_called + executable > limit.tool_limit then
               raise_core "AGENT_TOOL_CALL_LIMIT" "tool call limit"
         | _ -> ());
        List.iter (fun (action, active, interrupt_response, tool) ->
          Praxo_observation.within action (fun () ->
          try
          (match interrupt_response, tool with
          | Some text, _ ->
              let value = String text in
              messages := !messages @
                [tool_message (encode_json value) active.invocation_id];
              emit_stream "updates" !step (Object [
                ("messages", Number (float_of_int (List.length !messages)));
                ("tool", String active.invocation_name)])
          | None, Some tool ->
              check_deadline ();
              (match options.agent_call_limit with
               | Some limit -> limit.tools_called <- limit.tools_called + 1
               | None -> ());
              emit_event "tool.call" (Object [
                ("name", String active.invocation_name);
                ("arguments", active.invocation_arguments)]);
              emit_stream "tasks" !step (Object [
                ("status", String "start");
                ("name", String active.invocation_name);
                ("arguments", active.invocation_arguments)]);
              let outcome =
                try Ok (Praxo_observation.attempt "tool.attempt" (fun () ->
                  let value = tool.tool_invoke active.invocation_arguments in
                  check_deadline (); value))
                with error ->
                  let backtrace = Printexc.get_raw_backtrace () in
                  Error (error, backtrace)
              in
              check_deadline ();
              (match outcome with
               | Error (error, backtrace) ->
                   emit_stream "tasks" !step (Object [
                     ("status", String "end");
                     ("name", String active.invocation_name);
                     ("result", Null);
                     ("error", String (agent_error_message error))]);
                   Printexc.raise_with_backtrace error backtrace
               | Ok raw ->
                   emit_stream "tasks" !step (Object [
                     ("status", String "end");
                     ("name", String active.invocation_name);
                     ("result", raw)]);
                   let value = if options.agent_pii then redact_value raw else raw in
                   messages := !messages @
                     [tool_message (encode_json value) active.invocation_id];
                   emit_stream "updates" !step (Object [
                     ("messages", Number (float_of_int (List.length !messages)));
                     ("tool", String active.invocation_name)]))
          | None, None -> raise_core "INTERNAL" "agent: prepared tool is missing");
          Praxo_observation.finish action
          with error -> Praxo_observation.finish ~error action; raise error)
        ) prepared
      end
    done;
    match !result with Some value -> value | None -> raise_core "AGENT_MAX_STEPS" "maximum steps exceeded"
  with error ->
    let backtrace = Printexc.get_raw_backtrace () in
    let final_error =
      if deadline_expired () then
        match error with
        | Core_error ("AGENT_DEADLINE_EXCEEDED", _) -> error
        | _ ->
            let mapped = Core_error ("AGENT_DEADLINE_EXCEEDED",
              "agent: execution deadline exceeded") in
            attach_secondary mapped error
      else error
    in
    let message = agent_error_message final_error in
    (match final_error with
     | Core_error ("AGENT_CANCELLED", _) ->
         (try
            emit_stream "values" 0 (Object [
              ("status", String "cancelled");
              ("reason", String "AGENT_CANCELLED")])
          with projection_error ->
            ignore (attach_secondary final_error projection_error))
     | _ -> ());
    (try emit_failed message with reporting_error ->
      ignore (attach_secondary final_error reporting_error));
    (try
       let state, reason =
         match final_error with
         | Core_error ("AGENT_CANCELLED", _) -> ("cancelled", "AGENT_CANCELLED")
         | _ ->
             let code = error_code final_error in
             ("failed", if code = "" then "EXECUTION_INTERNAL" else code)
       in
       record_run_outcome options.agent_outcome_ledger run_id
         session.session_id state reason
     with ledger_error ->
       ignore (attach_secondary final_error ledger_error));
    Printexc.raise_with_backtrace final_error backtrace
  with error ->
    List.iter (Praxo_observation.finish ~error) !pending; raise error))

let run_agent options session prompt =
  (match options.agent_deadline with
   | Some timeout when timeout <= 0.0 ->
       raise_core "AGENT_DEADLINE_EXCEEDED" "agent: execution deadline exceeded"
   | _ -> ());
  match options.agent_deadline with
  | Some timeout ->
      with_deadline_context timeout (fun () ->
        run_agent_impl options session prompt)
  | None -> run_agent_impl options session prompt

