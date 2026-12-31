open Praxo_types
module C = Praxo_correlation
open Praxo_spec05_support

let execute_op op input =
  if op = "validate" then
    let snapshot = json_or_null input "snapshot" in
    if bool_field "untrusted" input then C.validate_snapshot_untrusted snapshot
    else C.validate_snapshot snapshot
  else if op = "start_run" then
    C.start_run (maybe_null input "parent") (json_or_null input "run_id")
      (maybe_null input "session_id") (maybe_null input "host")
  else if op = "start_action" then
    C.start_action (json_or_null input "snapshot") (json_or_null input "action_id")
  else if op = "start_attempt" then
    C.start_attempt (json_or_null input "snapshot") (json_or_null input "attempt_id")
  else if op = "authorize_retry" then C.authorize_retry input
  else if op = "resume_run" then
    C.resume_run (json_or_null input "previous") (json_or_null input "new_run_id")
      (maybe_null input "checkpoint_ref") (arg_default input "relation" (String "resume-of"))
      (maybe_null input "host_scope_ref")
  else if op = "add_causal_link" then
    C.add_causal_link (json_or_null input "snapshot") (json_or_null input "link")
      (bool_field "untrusted" input)
  else if op = "add_domain_ref" then
    C.add_domain_ref (json_or_null input "snapshot") (json_or_null input "ref")
      (bool_field "untrusted" input)
  else if op = "resolve_context" then
    C.resolve_context (maybe_null input "explicit") (maybe_null input "ambient")
      (bool_field "untrusted_explicit" input)
  else if op = "project" then
    C.project (json_or_null input "snapshot") (bool_field "include_scope_ref" input)
      (bool_field "include_domain_refs" input)
  else if op = "validate_traceparent" then C.validate_traceparent input
  else if op = "format_traceparent" then
    C.format_traceparent (json_or_null input "trace_id") (json_or_null input "span_id")
      (arg_default input "flags" (String "01"))
  else if op = "validate_tracestate" then C.validate_tracestate input
  else if op = "encode_observation" then
    C.encode_observation (maybe_null input "trace_id") (maybe_null input "span_id")
      (arg_default input "flags" (String "01")) (maybe_null input "tracestate")
      (maybe_null input "traceparent")
  else if op = "decode_observation" then C.decode_observation input
  else if op = "encode_envelope" then C.encode_envelope (json_or_null input "snapshot")
  else if op = "decode_envelope" then C.decode_envelope input
  else if op = "encode_worker" then String (C.encode_worker (json_or_null input "snapshot"))
  else if op = "decode_worker" then C.decode_worker (json_or_null input "payload")
  else if op = "encode_mcp_meta" then C.encode_mcp_meta (json_or_null input "snapshot")
  else if op = "decode_mcp_meta" then C.decode_mcp_meta input
  else if op = "adopt_worker_context" then
    C.adopt_worker_context (json_or_null input "payload") (json_or_null input "local_run_id")
      (maybe_null input "session_id") (maybe_null input "host_scope_ref")
  else if op = "adopt_mcp_context" then
    C.adopt_mcp_context (json_or_null input "meta") (json_or_null input "local_run_id")
      (maybe_null input "session_id") (maybe_null input "host_scope_ref")
  else if op = "map_ref" then
    C.map_ref (json_or_null input "product") (json_or_null input "kind")
      (json_or_null input "record") (bool_field "trusted" input)
  else if op = "map_nomivela_evidence" then
    C.map_nomivela_evidence (json_or_null input "record")
  else if op = "map_eidovela_context" then
    C.map_eidovela_context (json_or_null input "record") (json_or_null input "profile")
  else if op = "map_symbivela_record" then
    C.map_symbivela_record (json_or_null input "record")
  else if op = "map_rheovela_record" then
    C.map_rheovela_record (json_or_null input "record")
  else if op = "map_aegivela_record" then
    C.map_aegivela_record (json_or_null input "record")
  else if op = "map_harmovela_envelope" then
    C.map_harmovela_envelope (json_or_null input "record")
  else if op = "map_ontovela_assertion" then
    C.map_ontovela_assertion (json_or_null input "record")
  else if op = "map_ontovela_effect" then
    C.map_ontovela_effect (json_or_null input "record")
  else if op = "map_kelivela_record" then
    C.map_kelivela_record (json_or_null input "record")
  else failwith ("unknown vector op: " ^ op)

let execute_case case =
  let op = str_field "op" case in
  let input = match P.field "input" case with Some item -> item | None -> Object [] in
  try
    let result = execute_op op input in
    Object [("ok", Bool true); ("result", result)]
  with C.Correlation_error (code, _) ->
    Object [("ok", Bool false); ("code", String code)]

let run_vectors () =
  let total = ref 0 in
  List.iter (fun name ->
    let data = fixture name in
    check (str_field "specVersion" data = "0.5.0") (name ^ " specVersion");
    List.iter (fun case ->
      let actual = execute_case case in
      let expected = match P.field "expect" case with Some item -> item | None -> Null in
      check (P.json_equal actual expected)
        (name ^ "/" ^ str_field "id" case);
      incr total) (arrays_of "cases" data)) ["correlation.json"; "propagation.json"; "mapping.json"];
  check (!total = 56) ("vector total: " ^ string_of_int !total)


let run_all () =
  Printf.printf "SPEC05 OCaml correlation specRoot=%s\n%!" (spec_root ());
  run_vectors ();
  Praxo_spec05_cor.run_cor ();
  Printf.printf "SPEC05-OCAML-PASS vectors=56 cor=24 correlation=0.5.0\n%!"

let () = run_all ()
