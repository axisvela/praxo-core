open Praxo_core
open Praxo_candidate_contract

let rec candidate_error_message error =
  match error with
  | Core_error (_, message) -> message
  | Execution_failure failure -> candidate_error_message failure.failure_cause
  | _ -> Printexc.to_string error

let unwrap_error error =
  match error with
  | Execution_failure failure -> failure.failure_cause
  | _ -> error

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
