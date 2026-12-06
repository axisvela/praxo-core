open Praxo_core

let candidate_version = "0.14.0"
let target_spec_version = "0.3.0"

type failure = {
  failure_code : string;
  failure_category : string;
  failure_operation : string;
  failure_cause : exn;
}

exception Execution_failure of failure

module Boundary = struct
  type entry = {
    entry_category : string;
    entry_owner : string option;
    entry_multi : string list;
  }

  let known = [
    ("AGENT_MODEL_REQUIRED", { entry_category = "configuration"; entry_owner = Some "run.validate"; entry_multi = [] });
    ("AGENT_POLICY_REQUIRED", { entry_category = "configuration"; entry_owner = Some "run.validate"; entry_multi = [] });
    ("AGENT_TOOL_SCOPE_REQUIRED", { entry_category = "configuration"; entry_owner = Some "run.validate"; entry_multi = [] });
    ("AGENT_INVALID_OPTIONS", { entry_category = "configuration"; entry_owner = Some "run.validate"; entry_multi = [] });
    ("MODEL_CONFIG", { entry_category = "configuration"; entry_owner = Some "run.validate"; entry_multi = [] });
    ("AGENT_POLICY_DENIED", { entry_category = "governance"; entry_owner = Some "policy.authorize"; entry_multi = [] });
    ("AGENT_TOOL_NOT_ALLOWED", { entry_category = "governance"; entry_owner = Some "tool.authorize"; entry_multi = [] });
    ("AGENT_TOOL_NOT_SELECTED", { entry_category = "governance"; entry_owner = Some "tool.authorize"; entry_multi = [] });
    ("AGENT_APPROVAL_DENIED", { entry_category = "governance"; entry_owner = None; entry_multi = ["approval.decide"; "tool.authorize"] });
    ("AGENT_INTERRUPT_UNHANDLED", { entry_category = "configuration"; entry_owner = Some "approval.decide"; entry_multi = [] });
    ("AGENT_INTERRUPT_DECISION_INVALID", { entry_category = "governance"; entry_owner = Some "approval.decide"; entry_multi = [] });
    ("TOOL_NOT_FOUND", { entry_category = "tool"; entry_owner = Some "tool.resolve"; entry_multi = [] });
    ("TOOL_RESULT", { entry_category = "tool"; entry_owner = Some "tool.result"; entry_multi = [] });
    ("TOOL_ARGUMENTS_INVALID", { entry_category = "tool"; entry_owner = Some "tool.validate"; entry_multi = [] });
    ("TOOL_INVOCATION_FAILED", { entry_category = "tool"; entry_owner = Some "tool.invoke"; entry_multi = [] });
    ("AGENT_MAX_STEPS", { entry_category = "resource"; entry_owner = Some "run.execute"; entry_multi = [] });
    ("AGENT_MAX_TOKENS", { entry_category = "resource"; entry_owner = Some "run.execute"; entry_multi = [] });
    ("AGENT_CONTEXT_BUDGET", { entry_category = "resource"; entry_owner = Some "context.prepare"; entry_multi = [] });
    ("AGENT_TOOL_CALL_LIMIT", { entry_category = "resource"; entry_owner = Some "tool.invoke"; entry_multi = [] });
    ("AGENT_MODEL_CALL_LIMIT", { entry_category = "resource"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"] });
    ("AGENT_SUBAGENT_UPDATE_UNSUPPORTED", { entry_category = "lifecycle"; entry_owner = Some "subagent.update"; entry_multi = [] });
    ("AGENT_RUBRIC_FAILED", { entry_category = "governance"; entry_owner = Some "evaluation.grade"; entry_multi = [] });
    ("CHECKPOINT_TYPE_NOT_ALLOWED", { entry_category = "governance"; entry_owner = Some "checkpoint.decode"; entry_multi = [] });
    ("CHECKPOINT_ERROR", { entry_category = "lifecycle"; entry_owner = Some "checkpoint.store"; entry_multi = [] });
    ("HTTP_BODY_TOO_LARGE", { entry_category = "resource"; entry_owner = Some "http.read"; entry_multi = [] });
    ("PLUGIN_NOT_ACTIVE", { entry_category = "lifecycle"; entry_owner = Some "plugin.transition"; entry_multi = [] });
    ("PLUGIN_INVALID_TRANSITION", { entry_category = "lifecycle"; entry_owner = Some "plugin.transition"; entry_multi = [] });
    ("PLUGIN_DRAIN_TIMEOUT", { entry_category = "lifecycle"; entry_owner = Some "plugin.drain"; entry_multi = [] });
    ("PLUGIN_DRAIN_CANCELED", { entry_category = "lifecycle"; entry_owner = Some "plugin.drain"; entry_multi = [] });
    ("PLUGIN_INFLIGHT_UNDERFLOW", { entry_category = "internal"; entry_owner = Some "plugin.release"; entry_multi = [] });
    ("PLUGIN_INVALID_MANIFEST", { entry_category = "configuration"; entry_owner = Some "plugin.validate"; entry_multi = [] });
    ("AGENT_ABORTED", { entry_category = "lifecycle"; entry_owner = Some "run.execute"; entry_multi = [] });
    ("AGENT_CANCELLED", { entry_category = "lifecycle"; entry_owner = None; entry_multi = ["run.execute"; "model.generate"; "model.stream"; "tool.invoke"] });
    ("AGENT_DEADLINE_EXCEEDED", { entry_category = "lifecycle"; entry_owner = None; entry_multi = ["run.execute"; "model.generate"; "model.stream"; "tool.invoke"] });
    ("AGENT_STREAM", { entry_category = "lifecycle"; entry_owner = None; entry_multi = ["model.stream"; "stream.deliver"] });
    ("AGENT_MIDDLEWARE", { entry_category = "internal"; entry_owner = Some "middleware.invoke"; entry_multi = [] });
    ("MIDDLEWARE_FAILED", { entry_category = "internal"; entry_owner = Some "middleware.invoke"; entry_multi = [] });
    ("HOOK_FAILED", { entry_category = "internal"; entry_owner = Some "hook.invoke"; entry_multi = [] });
    ("AGENT_OFFLOAD", { entry_category = "internal"; entry_owner = Some "tool.result"; entry_multi = [] });
    ("PRAXO_ERROR", { entry_category = "internal"; entry_owner = Some "run.execute"; entry_multi = [] });
    ("EXECUTION_INTERNAL", { entry_category = "internal"; entry_owner = Some "run.execute"; entry_multi = [] });
    ("EXECUTION_CLEANUP_FAILED", { entry_category = "lifecycle"; entry_owner = Some "run.cleanup"; entry_multi = [] });
    ("AGENT_POLICY_FAILED", { entry_category = "governance"; entry_owner = Some "policy.authorize"; entry_multi = [] });
    ("POLICY_ERROR", { entry_category = "governance"; entry_owner = None; entry_multi = ["policy.authorize"; "run.validate"] });
    ("AGENT_MODEL_FAILED", { entry_category = "model"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"] });
    ("MODEL_OPERATION_UNSUPPORTED", { entry_category = "model"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"] });
    ("MODEL_HTTP", { entry_category = "transport"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"] });
    ("MODEL_RESPONSE", { entry_category = "model"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"] });
    ("MODEL_STREAM", { entry_category = "model"; entry_owner = Some "model.stream"; entry_multi = [] });
    ("AGENT_STRUCTURED_OUTPUT", { entry_category = "model"; entry_owner = None; entry_multi = ["model.generate"; "model.stream"; "middleware.invoke"] });
    ("SINK_DELIVERY_FAILED", { entry_category = "transport"; entry_owner = Some "sink.emit"; entry_multi = [] });
    ("STREAM_DELIVERY_FAILED", { entry_category = "transport"; entry_owner = Some "stream.deliver"; entry_multi = [] });
    ("MCP_ERROR", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_PROTOCOL", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_TRANSPORT", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_HANDSHAKE", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_PAGINATION", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_DUPLICATE_TOOL", { entry_category = "configuration"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_TOOL_ERROR", { entry_category = "tool"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_RPC", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_TIMEOUT", { entry_category = "transport"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_CLOSED", { entry_category = "lifecycle"; entry_owner = Some "mcp.call"; entry_multi = [] });
    ("MCP_CANCELLED", { entry_category = "lifecycle"; entry_owner = Some "mcp.call"; entry_multi = [] });
  ]

  let fallback = [
    ("run.validate", ("AGENT_INVALID_OPTIONS", "configuration"));
    ("policy.authorize", ("AGENT_POLICY_FAILED", "governance"));
    ("model.generate", ("AGENT_MODEL_FAILED", "model"));
    ("model.stream", ("AGENT_MODEL_FAILED", "model"));
    ("tool.resolve", ("TOOL_NOT_FOUND", "tool"));
    ("tool.invoke", ("TOOL_INVOCATION_FAILED", "tool"));
    ("tool.result", ("TOOL_RESULT", "tool"));
    ("middleware.invoke", ("MIDDLEWARE_FAILED", "internal"));
    ("hook.invoke", ("HOOK_FAILED", "internal"));
    ("sink.emit", ("SINK_DELIVERY_FAILED", "transport"));
    ("stream.deliver", ("STREAM_DELIVERY_FAILED", "transport"));
  ]

  let fallback_for operation =
    match List.assoc_opt operation fallback with
    | Some (code, category) -> (code, category, operation)
    | None -> ("EXECUTION_INTERNAL", "internal", "run.execute")

  let make error code category operation = {
    failure_code = code;
    failure_category = category;
    failure_operation = operation;
    failure_cause = error;
  }

  let classify operation error =
    match error with
    | Execution_failure failure -> failure
    | Core_error (code, _) ->
        begin match List.assoc_opt code known with
        | Some entry ->
            begin match entry.entry_owner with
            | Some owner -> make error code entry.entry_category owner
            | None ->
                if List.mem operation entry.entry_multi then
                  make error code entry.entry_category operation
                else
                  let fallback_code, category, owner = fallback_for operation in
                  make error fallback_code category owner
            end
        | None ->
            let fallback_code, category, owner = fallback_for operation in
            make error fallback_code category owner
        end
    | _ ->
        let fallback_code, category, owner = fallback_for operation in
        make error fallback_code category owner

  let at operation error =
    match error with
    | Execution_failure _ -> error
    | _ -> Execution_failure (classify operation error)

  let call operation thunk =
    try thunk () with error ->
      let backtrace = Printexc.get_raw_backtrace () in
      let classified = at operation error in
      if classified == error then
        Printexc.raise_with_backtrace error backtrace
      else
        Printexc.raise_with_backtrace classified backtrace

  let internal error = {
    failure_code = "EXECUTION_INTERNAL";
    failure_category = "internal";
    failure_operation = "run.execute";
    failure_cause = error;
  }

  let project error =
    match error with
    | Execution_failure failure -> failure
    | Core_error (code, _) ->
        let failure = classify "run.execute" error in
        if failure.failure_code = code then failure else internal error
    | _ -> internal error
end

type options = {
  base : agent_options;
  scope : string list option;
  allow_no_policy : bool;
  allow_all_tools : bool;
}

let options model = {
  base = agent_options model;
  scope = None;
  allow_no_policy = false;
  allow_all_tools = false;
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
    agent_tools = List.map (fun tool -> tool) base.agent_tools;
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

let execute effective scope session prompt =
  let max_steps = if effective.agent_max_steps > 0 then effective.agent_max_steps else 8 in
  let max_tokens = effective.agent_max_tokens in
  let model = effective.agent_model in
  let tools = effective.agent_tools in
  let call_limit = effective.agent_call_limit in
  let on_delta = effective.agent_on_delta in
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
  let terminal = ref false in
  let emit_event event_type data =
    match events with
    | Some sink -> Boundary.call "sink.emit" (fun () ->
        sink (event_make event_type session.session_id (Some run_id) data))
    | None -> ()
  in
  let emit_failed error =
    let data = projection_json (Boundary.project error) in
    try emit_event "run.failed" data with _ -> ()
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
  try
    emit_event "run.started" Null;
    let total = ref (usage_make 0 0) in
    let step = ref 0 in
    let result = ref None in
    while !result = None do
      if !step >= max_steps then raise_core "AGENT_MAX_STEPS" "maximum steps exceeded";
      incr step;
      authorize "model.generate";
      let specs =
        let specs = List.filter (fun tool -> List.mem tool.tool_name scope) tools in
        let specs = List.map (fun tool -> tool_spec_make tool.tool_name tool.tool_description) specs in
        match effective.agent_tool_selection with
        | None -> specs
        | Some selection -> select_tools selection specs
      in
      (match call_limit with Some limit -> call_limit_model limit | None -> ());
      let request_messages =
        if effective.agent_pii then List.map redact_message !messages else !messages in
      let request = request_make request_messages specs in
      let response =
        match on_delta with
        | Some handler ->
            let deliver delta = Boundary.call "stream.deliver" (fun () -> handler delta) in
            (match model.generate_stream with
             | Some stream ->
                 Boundary.call "model.stream" (fun () -> validate_response (stream request deliver))
             | None ->
                 Boundary.call "model.stream" (fun () ->
                   raise_core "MODEL_OPERATION_UNSUPPORTED" "streaming unsupported"))
        | None ->
            Boundary.call "model.generate" (fun () ->
              validate_response (model.generate request))
      in
      total := usage_add !total response.response_usage;
      if max_tokens > 0 && (!total).input_tokens + (!total).output_tokens > max_tokens then
        raise_core "AGENT_MAX_TOKENS" "token budget exceeded";
      messages := !messages @ [response.response_message];
      if response.response_message.message_calls = [] then begin
        let output =
          match structured with
          | None -> response.response_message.message_content
          | Some config ->
              let value, code = structured_apply config response.response_message.message_content in
              (match value with
               | Some text -> text
               | None -> raise_core code "structured output failed")
        in
        terminal := true;
        emit_event "run.completed" Null;
        result := Some (run_result_make run_id output !step !total)
      end else begin
        let prepared = List.map (fun call ->
          let original_name = call.invocation_name in
          let original_arguments = call.invocation_arguments in
          if not (List.mem original_name scope) then
            raise_core "AGENT_TOOL_NOT_ALLOWED"
              ("agent: tool " ^ original_name ^ " is not allowed");
          (match effective.agent_tool_selection with
           | None -> ()
           | Some selection -> check_tool_selected selection original_name);
          authorize_action "tool.invoke" original_name original_arguments;
          let active, interrupt_response = apply_interrupt call in
          match interrupt_response with
          | Some text -> (active, Some text, None)
          | None ->
              if not (List.mem active.invocation_name scope) then
                raise_core "AGENT_TOOL_NOT_ALLOWED"
                  ("agent: tool " ^ active.invocation_name ^ " is not allowed");
              if active.invocation_name <> original_name ||
                 not (json_equal active.invocation_arguments original_arguments) then
                authorize_action "tool.invoke" active.invocation_name active.invocation_arguments;
              match find_tool tools active.invocation_name with
              | None -> raise_core "TOOL_NOT_FOUND" ("tool not found: " ^ active.invocation_name)
              | Some tool -> (active, None, Some tool)
        ) response.response_message.message_calls in
        (match call_limit with
         | Some limit when limit.tool_limit > 0 ->
             let executable = List.fold_left (fun count (_, response, _) ->
               if response = None then count + 1 else count) 0 prepared in
             if limit.tools_called + executable > limit.tool_limit then
               raise_core "AGENT_TOOL_CALL_LIMIT" "tool call limit"
         | _ -> ());
        List.iter (fun (active, interrupt_response, tool) ->
          match interrupt_response, tool with
          | Some text, _ ->
              messages := !messages @
                [tool_message (encode_json (String text)) active.invocation_id]
          | None, Some tool ->
              (match call_limit with
               | Some limit -> limit.tools_called <- limit.tools_called + 1
               | None -> ());
              emit_event "tool.call" (Object [
                ("name", String active.invocation_name);
                ("arguments", active.invocation_arguments)]);
              let value = Boundary.call "tool.invoke" (fun () ->
                tool.tool_invoke active.invocation_arguments) in
              let value = if effective.agent_pii then redact_value value else value in
              let encoded = Boundary.call "tool.result" (fun () -> encode_json value) in
              messages := !messages @ [tool_message encoded active.invocation_id]
          | None, None -> raise_core "INTERNAL" "agent: prepared tool is missing"
        ) prepared
      end
    done;
    match !result with
    | Some value -> value
    | None -> raise_core "AGENT_MAX_STEPS" "maximum steps exceeded"
  with error ->
    let backtrace = Printexc.get_raw_backtrace () in
    if not !terminal then emit_failed error;
    Printexc.raise_with_backtrace error backtrace

let run candidate session prompt =
  Boundary.call "run.execute" (fun () ->
    let effective, scope = Boundary.call "run.validate" (fun () -> snapshot candidate) in
    execute effective scope session prompt)

let run_stream candidate session prompt on_delta =
  let candidate = {
    candidate with
    base = { candidate.base with agent_on_delta = Some on_delta };
  } in
  run candidate session prompt
