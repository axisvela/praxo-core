open Praxo_core

type outcome_record = Praxo_core.outcome_record = {
  outcome_run_id : string;
  outcome_session_id : string;
  outcome_state : string;
  outcome_reason : string;
  outcome_effect_certainty : string;
  outcome_retry_authorized : bool;
}
type outcome_ledger = Praxo_core.outcome_ledger = {
  record_outcome : outcome_record -> unit;
}
type memory_outcome_ledger = Praxo_core.memory_outcome_ledger

let attach_secondary = Praxo_core.attach_secondary
let secondary_errors = Praxo_core.secondary_errors
let attach_result_secondary = Praxo_core.attach_result_secondary
let result_secondary_errors = Praxo_core.result_secondary_errors
let with_deadline_context = Praxo_core.with_deadline_context
let current_deadline = Praxo_core.current_deadline
let remaining_time = Praxo_core.remaining_time
let deadline_expired = Praxo_core.deadline_expired
let deadline_owned = Praxo_core.deadline_owned
let validate_outcome_record = Praxo_core.validate_outcome_record
let memory_outcome_ledger = Praxo_core.memory_outcome_ledger
let memory_outcome_ledger_record = Praxo_core.memory_outcome_ledger_record
let memory_outcome_ledger_load = Praxo_core.memory_outcome_ledger_load
let memory_outcome_ledger_records = Praxo_core.memory_outcome_ledger_records
let outcome_ledger_of_memory = Praxo_core.outcome_ledger_of_memory
let record_run_outcome = Praxo_core.record_run_outcome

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
    | _ ->
        let classified = Execution_failure (classify operation error) in
        List.iter (fun secondary ->
          ignore (attach_secondary classified secondary)) (secondary_errors error);
        classified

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

  let catalog code = List.assoc_opt code known

  let metric_operation_allowed entry operation =
    match entry.entry_owner with
    | Some owner -> owner = operation
    | None -> List.mem operation entry.entry_multi
end

type effect_certainty = Committed | No_effect | Unknown

let effect_certainty_name = function
  | Committed -> "committed"
  | No_effect -> "no-effect"
  | Unknown -> "unknown"

let effect_certainties = ["committed"; "no-effect"; "unknown"]
let execution_states = ["completed"; "failed"; "cancelled"]
let metric_fields = ["code"; "category"; "operation"]

type execution_outcome = {
  outcome_state : string;
  outcome_reason : string;
  outcome_certainty : effect_certainty;
  outcome_retry : bool;
}

let effects ?(effect_verified = false) ?(pre_effect_verified = false)
    ?(retry_safe = false) () =
  if effect_verified && pre_effect_verified then
    invalid_arg "contradictory effect evidence";
  let certainty =
    if effect_verified then Committed
    else if pre_effect_verified then No_effect
    else Unknown
  in
  let retry = retry_safe && certainty <> Unknown in
  (certainty, retry)

let execution_outcome state reason certainty ?(retry_authorized = false) () =
  if not (List.mem state execution_states) then
    invalid_arg "invalid execution state";
  if reason = "" then invalid_arg "reason code required";
  if retry_authorized && certainty = Unknown then
    invalid_arg "retry requires verified effect certainty";
  {
    outcome_state = state;
    outcome_reason = reason;
    outcome_certainty = certainty;
    outcome_retry = retry_authorized;
  }

let outcome ?(effect_verified = false) ?(pre_effect_verified = false)
    ?(retry_safe = false) state reason =
  let certainty, retry =
    effects ~effect_verified ~pre_effect_verified ~retry_safe ()
  in
  execution_outcome state reason certainty ~retry_authorized:retry ()

let metric_labels labels =
  let key name =
    match List.assoc_opt name labels with
    | Some value -> value
    | None -> invalid_arg ("missing metric label: " ^ name)
  in
  let keys = List.sort compare (List.map fst labels) in
  if keys <> List.sort compare metric_fields then
    invalid_arg "metric labels must be exactly code/category/operation";
  let code = key "code" in
  let category = key "category" in
  let operation = key "operation" in
  if code = "" || category = "" || operation = "" then
    invalid_arg "metric labels must be nonempty";
  match Boundary.catalog code with
  | None -> invalid_arg "unknown metric code"
  | Some entry ->
      if entry.entry_category <> category ||
         not (Boundary.metric_operation_allowed entry operation) then
        invalid_arg "metric labels do not match catalog";
      [("code", code); ("category", category); ("operation", operation)]

let metric_labels_from_error error =
  let failure = Boundary.project error in
  metric_labels [
    ("code", failure.failure_code);
    ("category", failure.failure_category);
    ("operation", failure.failure_operation);
  ]
