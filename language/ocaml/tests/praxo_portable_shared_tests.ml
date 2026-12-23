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
  List.iter
    (fun manifest_name ->
      let manifest =
        parse_json (read_file (proposal_root ^ "/fixtures/" ^ manifest_name))
      in
      List.iter
        (fun entry ->
          let file = text_at "file" entry in
          let text = read_file (proposal_root ^ "/" ^ file) in
          let allow_no_policy =
            match field_bool "hostAllowNoPolicy" entry with
            | Some value -> value
            | None -> false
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
                  (List.exists
                     (fun item -> item.stage = stage && item.code = code)
                     diagnostics)
                  (file ^ " missing " ^ stage ^ "/" ^ code))
              (field_array "expect" entry)
          end)
        (field_array "cases" manifest))
    ["manifest.json"; "mcp-manifest.json"]

let make_bindings ~model_factory ~tool_factory ~policy_factory ~capabilities =
  { model_factory;
    tool_factory;
    policy_factory;
    capabilities;
    model_with_hints = None;
    extension_supported = None;
    extension_resolve = None;
    extension_plan = None;
    extension_install = None;
    extension_activate = None;
    extension_cleanup = None;
    mcp_server = None }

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
  make_bindings
    ~model_factory:(fun _ _ -> model)
    ~tool_factory:(fun _ _ -> tool)
    ~policy_factory:(fun _ -> policy)
    ~capabilities:["final-tool-reauthorization"]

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
    make_bindings
      ~model_factory:(fun _ _ -> incr binds; static_model "unused")
      ~tool_factory:(fun _ _ -> tool_make "unused" "" (fun value -> value))
      ~policy_factory:(fun _ -> fun _ -> decision_make true "")
      ~capabilities:[]
  in
  expect_error (fun () -> load text bindings default_options) "CONFIG_SCOPE_UNKNOWN_TOOL";
  check (!binds = 0) "invalid config does not bind model"

let test_contract_and_ceiling () =
  let text = read_file (proposal_root ^ "/example.catalog-read.json") in
  let unsupported = replace_all text "0.3.0" "9.9.9" in
  let bindings =
    make_bindings
      ~model_factory:(fun _ _ -> static_model "unused")
      ~tool_factory:(fun _ _ -> tool_make "unused" "" (fun value -> value))
      ~policy_factory:(fun _ -> fun _ -> decision_make true "")
      ~capabilities:["final-tool-reauthorization"]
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

let test_model_hints () =
  let text = read_file (proposal_root ^ "/example.catalog-read.json") in
  let fallback_calls = ref 0 in
  let captured = ref None in
  let bindings =
    { (make_bindings
         ~model_factory:(fun _ _ -> incr fallback_calls; static_model "unused")
         ~tool_factory:(fun _ _ -> tool_make "catalog.lookup" "lookup" (fun value -> value))
         ~policy_factory:(fun _ -> fun _ -> decision_make true "")
         ~capabilities:["final-tool-reauthorization"])
      with
      model_with_hints =
        Some
          (fun _ _ hints ->
            captured := Some hints;
            static_model "unused") }
  in
  ignore (load text bindings default_options);
  check (!fallback_calls = 0) "hints factory replaces the fallback factory";
  match !captured with
  | None -> check false "model hints were not forwarded"
  | Some hints ->
      check (hints.hints_base_url = "https://models.example.com/v1") "baseUrl hint";
      check (hints.hints_credential_env = "PRAXO_API_KEY") "credential env hint";
      check (hints.hints_timeout_ms = 30000) "timeout hint"

let test_extension_installer_order () =
  let text = read_file (proposal_root ^ "/valid/with-extensions.json") in
  let events = ref [] in
  let record event = events := !events @ [event] in
  let bindings =
    { (make_bindings
         ~model_factory:(fun _ _ -> static_model "unused")
         ~tool_factory:(fun _ _ -> tool_make "unused" "" (fun value -> value))
         ~policy_factory:(fun _ -> fun _ -> decision_make true "")
         ~capabilities:[])
      with
      extension_plan =
        Some
          (fun id _ ->
            record ("plan:" ^ id);
            { plan_id = id;
              plan_version = "1.0.0";
              plan_digest = "sha256:test";
              plan_permissions = [] });
      extension_install = Some (fun plan -> record ("install:" ^ plan.plan_id));
      extension_activate = Some (fun plan -> record ("activate:" ^ plan.plan_id)) }
  in
  ignore (load text bindings default_options);
  check
    (!events =
       [ "plan:middleware.pii-redaction.v1";
         "plan:memory.vector.v1";
         "install:middleware.pii-redaction.v1";
         "activate:middleware.pii-redaction.v1";
         "install:memory.vector.v1";
         "activate:memory.vector.v1" ])
    "plan, install, activate order"

let test_extension_cleanup () =
  let text = read_file (proposal_root ^ "/valid/with-extensions.json") in
  let events = ref [] in
  let record value = events := value :: !events in
  let bindings =
    { (make_bindings
         ~model_factory:(fun _ _ -> static_model "unused")
         ~tool_factory:(fun _ _ -> tool_make "unused" "" (fun value -> value))
         ~policy_factory:(fun _ -> fun _ -> decision_make true "")
         ~capabilities:[])
      with
      extension_plan =
        Some
          (fun id _ ->
            { plan_id = id;
              plan_version = "1.0.0";
              plan_digest = "sha256:test";
              plan_permissions = [] });
      extension_install =
        Some
          (fun plan ->
            record ("install:" ^ plan.plan_id);
            if plan.plan_id = "memory.vector.v1" then raise Exit);
      extension_activate = Some (fun plan -> record ("activate:" ^ plan.plan_id));
      extension_cleanup = Some (fun plan -> record ("cleanup:" ^ plan.plan_id)) }
  in
  expect_error
    (fun () -> ignore (load text bindings default_options))
    "CONFIG_EXTENSION_UNRESOLVED";
  check (List.mem "cleanup:middleware.pii-redaction.v1" !events)
    "cleanup activated extension"

let test_extension_required_optional () =
  let text = read_file (proposal_root ^ "/valid/with-extensions.json") in
  let base () =
    make_bindings
      ~model_factory:(fun _ _ -> static_model "unused")
      ~tool_factory:(fun _ _ -> tool_make "unused" "" (fun value -> value))
      ~policy_factory:(fun _ -> fun _ -> decision_make true "")
      ~capabilities:[]
  in
  let plan id =
    { plan_id = id;
      plan_version = "1.0.0";
      plan_digest = "sha256:test";
      plan_permissions = [] }
  in
  let failing =
    { (base ()) with
      extension_plan = Some (fun _ _ -> raise (Failure "plan failed"));
      extension_install = Some (fun _ -> ());
      extension_activate = Some (fun _ -> ()) }
  in
  expect_error (fun () -> load text failing default_options)
    "CONFIG_EXTENSION_UNSUPPORTED";
  let optional =
    { (base ()) with
      extension_plan =
        Some
          (fun id _ ->
            if id = "memory.vector.v1" then raise (Failure "plan failed");
            plan id);
      extension_install = Some (fun _ -> ());
      extension_activate = Some (fun _ -> ()) }
  in
  ignore (load text optional default_options);
  let resolved =
    { (base ()) with
      extension_supported = Some (fun id -> id = "middleware.pii-redaction.v1");
      extension_resolve = Some (fun _ _ -> true) }
  in
  ignore (load text resolved default_options)

let test_mcp_binding () =
  let text = read_file (proposal_root ^ "/valid/with-mcp-servers.json") in
  let base_bindings =
    make_bindings
      ~model_factory:(fun _ _ -> static_model "unused")
      ~tool_factory:(fun _ _ -> tool_make "catalog.lookup" "lookup" (fun value -> value))
      ~policy_factory:(fun _ -> fun _ -> decision_make true "")
      ~capabilities:["final-tool-reauthorization"]
  in
  expect_error
    (fun () -> load text base_bindings default_options)
    "CONFIG_BINDING_UNRESOLVED";
  let resolved =
    { base_bindings with
      mcp_server =
        Some
          (fun identifier binding ->
            if identifier = "calendar.calendar-read.v1"
               && binding = "calendar.remote.v1"
            then
              Some
                { mcp_id = identifier;
                  mcp_binding = binding;
                  mcp_capabilities = ["tools.list"; "tools.call"] }
            else None) }
  in
  ignore (load text resolved default_options)

let () =
  test_fixture_manifest ();
  test_mcp_binding ();
  test_load_and_run ();
  test_policy_denial ();
  test_invalid_does_not_bind ();
  test_contract_and_ceiling ();
  test_input_bounds ();
  test_model_hints ();
  test_extension_installer_order ();
  test_extension_cleanup ();
  test_extension_required_optional ();
  print_endline "OCaml portable shared config tests passed"
