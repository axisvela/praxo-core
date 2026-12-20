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
