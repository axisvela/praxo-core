open Praxo_core
open Praxo_portable_shared_validation
open Praxo_portable_shared_config

let check condition message = if not condition then raise (Failure message)

let read_file path =
  let channel = open_in_bin path in
  let length = in_channel_length channel in
  let text = really_input_string channel length in
  close_in channel;
  text

let is_proposal_root path =
  Sys.file_exists (Filename.concat path "fixtures/manifest.json")

let rec find_proposal_root directory =
  let candidates =
    [ Filename.concat directory "spec/proposals/portable-config";
      Filename.concat directory "tests/spec/proposals/portable-config" ]
  in
  match List.find_opt is_proposal_root candidates with
  | Some path -> path
  | None ->
      let parent = Filename.dirname directory in
      if parent = directory then
        failwith "cannot locate spec/proposals/portable-config"
      else find_proposal_root parent

let proposal_root =
  if Array.length Sys.argv < 2 then find_proposal_root (Sys.getcwd ())
  else
    let base = Sys.argv.(1) in
    let candidates =
      [ base;
        Filename.concat base "spec/proposals/portable-config";
        Filename.concat base "tests/spec/proposals/portable-config" ]
    in
    match List.find_opt is_proposal_root candidates with
    | Some path -> path
    | None -> failwith ("cannot locate portable-config fixtures under " ^ base)

let replace_all text old replacement =
  let buffer = Buffer.create (String.length text) in
  let rec loop index =
    if index >= String.length text then ()
    else if index + String.length old <= String.length text &&
            String.sub text index (String.length old) = old then begin
      Buffer.add_string buffer replacement;
      loop (index + String.length old)
    end else begin
      Buffer.add_char buffer text.[index];
      loop (index + 1)
    end
  in
  loop 0;
  Buffer.contents buffer

let first_code diagnostics =
  match diagnostics with
  | [] -> ""
  | diagnostic :: _ -> diagnostic.code

let expect_error thunk expected =
  try
    ignore (thunk ());
    check false ("expected " ^ expected)
  with Shared_error diagnostics ->
    check (List.exists (fun item -> item.code = expected) diagnostics)
      ("expected " ^ expected ^ ", got " ^ first_code diagnostics)

let test_fixture_manifest () =
  let manifest = parse_json (read_file (proposal_root ^ "/fixtures/manifest.json")) in
  List.iter
    (fun entry ->
      let file = text_at "file" entry in
      let text = read_file (proposal_root ^ "/" ^ file) in
      let allow_no_policy =
        match field_bool "hostAllowNoPolicy" entry with Some value -> value | None -> false
      in
      let diagnostics = validate_text text allow_no_policy in
      if field_bool "valid" entry = Some true then
        check (diagnostics = []) (file ^ " should be valid")
      else begin
        check (diagnostics <> []) (file ^ " should be invalid");
        List.iter
          (fun expected ->
            let stage = text_at "stage" expected in
            let code = text_at "code" expected in
            check
              (List.exists (fun item -> item.stage = stage && item.code = code) diagnostics)
              (file ^ " missing " ^ stage ^ "/" ^ code))
          (field_array "expect" entry)
      end)
    (field_array "cases" manifest)

let example_bindings policy calls =
  let call = tool_invocation_make "call-1" "catalog.lookup" (Object [("id", String "x")]) in
  let model =
    scripted_model
      [ response_make (assistant_message "" [call]) (usage_make 0 0);
        response_make (assistant_message "done" []) (usage_make 0 0) ]
  in
  let tool =
    tool_make "catalog.lookup" "lookup"
      (fun _ -> incr calls; Object [("ok", Bool true)])
  in
  { model_factory = (fun _ _ -> model);
    tool_factory = (fun _ _ -> tool);
    policy_factory = (fun _ -> policy);
    capabilities = ["final-tool-reauthorization"] }

let test_load_and_run () =
  let text = read_file (proposal_root ^ "/example.catalog-read.json") in
  let calls = ref 0 in
  let options = load text (example_bindings (fun _ -> decision_make true "") calls) default_options in
  check (options.agent_max_steps = 8) "default max steps";
  check (options.agent_allowed_tools = ["catalog.lookup"]) "named scope";
  let result = run_agent options (session_make "s" []) "go" in
  check (result.result_output = "done") "agent output";
  check (!calls = 1) "tool called once"

let test_policy_denial () =
  let text = read_file (proposal_root ^ "/example.catalog-read.json") in
  let calls = ref 0 in
  let options = load text (example_bindings (fun _ -> decision_make false "denied") calls) default_options in
  let code =
    try
      ignore (run_agent options (session_make "s" []) "go");
      ""
    with error -> error_code error
  in
  check (code = "AGENT_POLICY_DENIED") ("policy denial code: " ^ code);
  check (!calls = 0) "denied tool not called"

let test_invalid_does_not_bind () =
  let text = read_file (proposal_root ^ "/semantics/named-undeclared-tool.json") in
  let binds = ref 0 in
  let bindings =
    { model_factory = (fun _ _ -> incr binds; static_model "unused");
      tool_factory = (fun _ _ -> tool_make "unused" "" (fun value -> value));
      policy_factory = (fun _ -> fun _ -> decision_make true "");
      capabilities = [] }
  in
  expect_error (fun () -> load text bindings default_options) "CONFIG_SCOPE_UNKNOWN_TOOL";
  check (!binds = 0) "invalid config does not bind model"

let test_contract_and_ceiling () =
  let text = read_file (proposal_root ^ "/example.catalog-read.json") in
  let unsupported = replace_all text "0.3.0" "9.9.9" in
  let bindings =
    { model_factory = (fun _ _ -> static_model "unused");
      tool_factory = (fun _ _ -> tool_make "unused" "" (fun value -> value));
      policy_factory = (fun _ -> fun _ -> decision_make true "");
      capabilities = ["final-tool-reauthorization"] }
  in
  expect_error (fun () -> load unsupported bindings default_options)
    "CONFIG_CONTRACT_UNSUPPORTED";
  let no_limits = read_file (proposal_root ^ "/valid/all-registered.json") in
  expect_error
    (fun () -> load no_limits bindings { default_options with max_steps_ceiling = 4 })
    "CONFIG_MAX_STEPS_CEILING"

let test_input_bounds () =
  let large = validate_text (String.make (1_048_576 + 1) ' ') false in
  check (first_code large = "CONFIG_INPUT_TOO_LARGE") "input size limit";
  let deep = validate_text (String.make 66 '[' ^ String.make 66 ']') false in
  check (first_code deep = "CONFIG_INPUT_TOO_DEEP") "depth limit"

let () =
  test_fixture_manifest ();
  test_load_and_run ();
  test_policy_denial ();
  test_invalid_does_not_bind ();
  test_contract_and_ceiling ();
  test_input_bounds ();
  print_endline "OCaml portable shared config tests passed"
