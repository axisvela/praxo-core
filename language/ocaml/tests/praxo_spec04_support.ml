open Praxo_core
module J = Praxo_contract04_json

let governance_fixture_file = "governance.json"
let configuration_fixture_file = "configuration.json"
let config_manifest_fixture_file = "config-manifest.json"
let delegation_fixture_file = "delegation.json"

let check condition message =
  if not condition then failwith ("SPEC04 check failed: " ^ message)

let read_file path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let is_spec_root path =
  Sys.file_exists (Filename.concat path ("contract-0.4.0/" ^ governance_fixture_file)) ||
  Sys.file_exists (Filename.concat path ("spec/contract-0.4.0/" ^ governance_fixture_file))

let resolve_spec_dir directory =
  let nested = Filename.concat directory "spec" in
  if Sys.file_exists (Filename.concat directory ("contract-0.4.0/" ^ governance_fixture_file)) then Some directory
  else if Sys.file_exists (Filename.concat nested ("contract-0.4.0/" ^ governance_fixture_file)) then Some nested
  else None

let rec find_spec_root directory depth =
  if depth > 12 then None
  else match resolve_spec_dir directory with
    | Some root -> Some root
    | None ->
        let parent = Filename.dirname directory in
        if parent = directory then None else find_spec_root parent (depth + 1)

let spec_root () =
  let candidates =
    let from_env = match Sys.getenv_opt "PRAXO_SPEC_ROOT" with
      | Some value when value <> "" -> [value]
      | _ -> []
    in
    let from_args =
      let collected = ref [] in
      for index = 1 to Array.length Sys.argv - 1 do
        let argument = Sys.argv.(index) in
        if not (String.starts_with ~prefix:"-" argument) then
          collected := !collected @ [argument; Filename.concat argument "spec"]
      done;
      !collected
    in
    from_env @ from_args @
    [Filename.concat (Sys.getcwd ()) "spec";
     Filename.concat (Sys.getcwd ()) "tests/spec";
     Sys.getcwd ()]
  in
  let rec try_candidates = function
    | [] ->
        (match from_env_match () with
         | Some _ as found -> found
         | None -> failwith ("active spec fixtures not found from " ^ Sys.getcwd ()))
    | candidate :: rest ->
        begin match find_spec_root candidate 0 with
        | Some _ as found -> found
        | None -> try_candidates rest
        end
  and from_env_match () =
    match Sys.getenv_opt "PRAXO_SPEC_ROOT" with
    | Some value when value <> "" ->
        begin match find_spec_root value 0 with
        | Some _ as found -> found
        | None ->
            let nested = Filename.concat value "spec" in
            find_spec_root nested 0
        end
    | _ -> None
  in
  match try_candidates candidates with
  | Some root -> root
  | None -> failwith ("active spec fixtures not found from " ^ Sys.getcwd ())

let fixture_path relative = Filename.concat (spec_root ()) relative

let fixture_json relative = parse_json (read_file (fixture_path relative))

let fixture_file name = fixture_json ("contract-0.4.0/" ^ name)

let governance_fixture () = fixture_file governance_fixture_file
let configuration_fixture () = fixture_file configuration_fixture_file
let config_manifest_fixture () = fixture_file config_manifest_fixture_file
let delegation_fixture () = fixture_file delegation_fixture_file
let portable_root () = Filename.concat (spec_root ()) "portable-config"

let promote text =
  J.replace_all text "\"contractVersion\": \"0.3.0\""
    "\"contractVersion\": \"0.4.0\""

let field key = function Object fields -> List.assoc_opt key fields | _ -> None
let string_field key value =
  match field key value with Some (String text) -> text | _ -> ""
let opt_string key value =
  match field key value with Some (String text) -> Some text | _ -> None
let bool_field ?(default = false) key value =
  match field key value with Some (Bool flag) -> flag | _ -> default
let int_field ?(default = 0) key value =
  match field key value with Some (Number number) -> int_of_float number | _ -> default
let array_field key value =
  match field key value with Some (Array items) -> items | _ -> []
let string_array_field key value =
  List.filter_map (function String text -> Some text | _ -> None) (array_field key value)
let has_key key value =
  match field key value with Some _ -> true | None -> false
let mapping_or_empty value = if J.is_object value then value else Object []
let json_array strings = Array (List.map (fun text -> String text) strings)

let rec merge_json target patch =
  match target, patch with
  | Object target_fields, Object patch_fields ->
      let updated = List.map (fun (key, value) ->
        match List.assoc_opt key patch_fields with
        | None -> (key, value)
        | Some patch_value ->
            begin match value, patch_value with
            | Object _, Object _ -> (key, merge_json value patch_value)
            | _ -> (key, patch_value)
            end) target_fields
      in
      let added = List.filter (fun (key, _) -> List.assoc_opt key target_fields = None)
          patch_fields in
      Object (updated @ added)
  | _ -> patch

let json_equal = Praxo_core.json_equal

let error_code_of_exn = function
  | Core_error (code, _) -> code
  | Praxo_candidate.Execution_failure failure -> failure.failure_code
  | _ -> ""

let decision allow reason = decision_make allow reason

let allow_policy _ = decision_make true ""
let deny_tools_policy action =
  decision_make (action.action_kind <> "tool.invoke") "denied"

let static_response content =
  response_make (assistant_message content []) (usage_make 0 0)

let static_model content = {
  generate = (fun _ -> static_response content);
  generate_stream = None;
}

let script_model script =
  let queue = ref script in
  let calls = ref 0 in
  let history = ref [] in
  let requests = ref [] in
  let model = {
    generate = (fun request ->
      incr calls;
      history := !history @ [request.request_messages];
      requests := !requests @ [request];
      match !queue with
      | [] -> failwith "script exhausted"
      | item :: rest ->
          queue := rest;
          let tool_calls =
            List.map (fun raw ->
              {
                invocation_id = string_field "id" raw;
                invocation_name = string_field "name" raw;
                invocation_arguments =
                  (match field "arguments" raw with Some value -> value | None -> Object []);
              }) (array_field "toolCalls" item)
          in
          let content = match opt_string "content" item with Some text -> text | None -> "" in
          response_make (assistant_message content tool_calls) (usage_make 0 0));
    generate_stream = None;
  } in
  (model, calls, history, requests)

let one_tool_script name =
  [
    Object [
      ("toolCalls", Array [
        Object [
          ("id", String "c1");
          ("name", String name);
          ("arguments", Object [("text", String "hello")]);
        ];
      ]);
    ];
    Object [("content", String "done")];
  ]

let one_tool_model name = script_model (one_tool_script name)

type effects = {
  mutable effects_value : int;
  effects_mutex : Mutex.t;
}

let make_effects () = { effects_value = 0; effects_mutex = Mutex.create () }

let effects_inc_threadsafe box =
  Mutex.lock box.effects_mutex;
  box.effects_value <- box.effects_value + 1;
  Mutex.unlock box.effects_mutex

let effects_snapshot box =
  Mutex.lock box.effects_mutex;
  let value = box.effects_value in
  Mutex.unlock box.effects_mutex;
  value

type event_log = {
  mutable events : string list;
  events_mutex : Mutex.t;
}

let make_event_log () = { events = []; events_mutex = Mutex.create () }

let log_event log text =
  Mutex.lock log.events_mutex;
  log.events <- log.events @ [text];
  Mutex.unlock log.events_mutex

let log_events log =
  Mutex.lock log.events_mutex;
  let value = log.events in
  Mutex.unlock log.events_mutex;
  value

let resource label = { Praxo_contract04_config_types.resource_label = label }

let default_installer ?log ?(fail_activate = false) ?(fail_cleanup = false) () =
  let record text = match log with Some target -> log_event target text | None -> () in
  {
    Praxo_contract04_config_types.plan = (fun id _ ->
      record ("plan:" ^ id);
      { plan_id = id; plan_version = "1.0.0"; plan_digest = "" });
    verify = (fun plan ->
      record ("verify:" ^ plan.plan_id);
      true);
    install = (fun plan ->
      record ("install:" ^ plan.plan_id);
      resource plan.plan_id);
    activate = (fun resource ->
      record ("activate:" ^ resource.resource_label);
      if fail_activate then failwith "activation failed");
    cleanup = (fun resource ->
      record ("cleanup:" ^ resource.resource_label);
      if fail_cleanup then failwith "cleanup failed");
  }

let base_bindings ?model ?policy ?tool ?capabilities ?mcp_planner
    ?(mcp_servers = []) ?supports_extension ?extension_installer () =
  let default_model = static_model "done" in
  let chosen_model = match model with Some value -> value | None -> default_model in
  {
    Praxo_contract04_config_types.model =
      Some (fun _ _ _ -> chosen_model);
    tool =
      Some (match tool with
        | Some factory -> factory
        | None -> (fun name _ ->
            tool_make name name (fun arguments -> arguments)));
    policy =
      Some (match policy with
        | Some factory -> factory
        | None -> (fun _ -> allow_policy));
    supports_capability = None;
    capabilities =
      (match capabilities with
       | Some values -> values
       | None -> ["final-tool-reauthorization"]);
    mcp_planner;
    mcp_servers;
    supports_extension;
    extension_installer;
  }

let minimal_document tools =
  let tool_defs =
    List.map (fun name ->
      Object [
        ("name", String name);
        ("binding", String ("tool." ^ name ^ ".v1"));
      ]) tools
  in
  Object [
    ("apiVersion", String "praxo.config/v1");
    ("contractVersion", String "0.4.0");
    ("agent", Object [
      ("model", Object [("adapter", String "fixture"); ("model", String "fixture")]);
      ("governance", Object [
        ("policy", Object [
          ("mode", String "required");
          ("binding", String "policy.read.v1");
        ]);
        ("toolScope", Object [("mode", String "all-registered")]);
      ]);
      ("tools", Array tool_defs);
    ]);
  ]

let with_servers ids =
  let document = minimal_document [] in
  let servers =
    List.map (fun id ->
      Object [
        ("id", String (id ^ ".v1"));
        ("binding", String ("mcp." ^ id ^ ".v1"));
        ("transport", String "host-bound");
        ("capabilities", json_array ["tools.list"; "tools.call"]);
      ]) ids
  in
  merge_json document (Object [("mcpServers", Array servers)])

let policy_error_or_code thunk =
  try
    ignore (thunk ());
    ""
  with error -> error_code_of_exn error
