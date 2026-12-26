open Praxo_core
module J = Praxo_contract04_json
module D = Praxo_contract04_diag
module T = Praxo_contract04_config_types
module A = Praxo_contract04_config_assembly
module S = Praxo_spec04_support

let matching_planner id binding_id =
  { T.binding = {
      mcp_id = id;
      mcp_binding = binding_id;
      mcp_capabilities = ["tools.list"; "tools.call"; "tools.read"];
    };
    open_resource = None;
    close_resource = None; }

let manifest_bindings () =
  S.base_bindings
    ~supports_extension:(fun _ -> true)
    ~extension_installer:(S.default_installer ())
    ~mcp_planner:matching_planner ()

let diagnostics_of_config_error = function
  | T.Config_error rejection -> rejection.T.diagnostics
  | _ -> []

let configuration_suite () =
  let manifest = S.config_manifest_fixture () in
  let count = ref 0 in
  let behavioral = ref 0 in
  List.iter (fun item ->
    let file = S.string_field "file" item in
    let path = Filename.concat (S.portable_root ()) file in
    let raw = S.read_file path in
    let promoted = S.promote raw in
    let allow_no_policy = S.bool_field ~default:false "hostAllowNoPolicy" item in
    let handle = ref None in
    let diagnostics = ref [] in
    (try
       handle := Some (A.assemble_bytes ~host_allow_no_policy:allow_no_policy promoted (manifest_bindings ()))
     with error ->
       match error with
       | T.Config_error rejection -> diagnostics := rejection.T.diagnostics
       | _ -> failwith ("unexpected manifest exception: " ^ Printexc.to_string error));
    let keys = List.map D.pair !diagnostics in
    let valid = S.bool_field ~default:false "valid" item in
    S.check ((!handle <> None) = valid)
      (file ^ " assembly mismatch " ^ (match keys with first :: _ -> first | [] -> ""));
    List.iter (fun expected ->
      let key = S.string_field "stage" expected ^ "/" ^ S.string_field "code" expected in
      S.check (List.mem key keys) (file ^ " missing " ^ key)
    ) (S.array_field "expect" item);
    (match !handle with
     | None -> ()
     | Some loaded ->
         let result = A.run loaded (session_make "manifest" []) "go" in
         S.check (result.result_output = "done") (file ^ " valid native run");
         ignore (A.close loaded);
         let document = parse_json promoted in
         let agent_spec = match S.field "agent" document with Some value -> value | None -> Object [] in
         let declared_names = List.map (fun tool_def -> S.string_field "name" tool_def)
             (S.array_field "tools" agent_spec) in
         let scope_node =
           S.mapping_or_empty
             (match S.field "governance" agent_spec with Some value -> value | None -> Null)
           |> fun governance -> S.mapping_or_empty
             (match S.field "toolScope" governance with Some value -> value | None -> Null)
         in
         let allowed =
           match S.string_field "mode" scope_node with
           | "named" -> S.string_array_field "names" scope_node
           | "none" -> []
           | _ -> declared_names
         in
         if allowed <> [] then begin
           let first_tool = List.hd allowed in
           List.iter (fun deny ->
             let binding_id =
               let policy_spec =
                 S.mapping_or_empty
                   (match S.field "governance" agent_spec with Some value -> value | None -> Null)
                 |> fun governance -> S.mapping_or_empty
                   (match S.field "policy" governance with Some value -> value | None -> Null)
               in
               match S.opt_string "binding" policy_spec with
               | Some value -> value
               | None -> "policy.read.v1"
             in
             let document_copy = S.merge_json document (Object [
               ("agent", Object [
                 ("governance", Object [
                   ("policy", Object [
                     ("mode", String "required");
                     ("binding", String binding_id);
                   ]);
                 ]);
               ]);
             ]) in
             let effects = S.make_effects () in
             let model, _calls, _history, _requests = S.one_tool_model first_tool in
             let chosen_policy =
               if deny then S.deny_tools_policy else S.allow_policy
             in
             let host = S.base_bindings
                 ~model
                 ~policy:(fun _ -> chosen_policy)
                 ~tool:(fun name _ ->
                   tool_make name name (fun arguments ->
                     S.effects_inc_threadsafe effects;
                     ignore arguments;
                     String "ok"))
                 ~supports_extension:(fun _ -> true)
                 ~extension_installer:(S.default_installer ())
                 ~mcp_planner:matching_planner ()
             in
             let loaded = A.assemble_bytes (encode_json document_copy) host in
             let code =
               try
                 ignore (A.run loaded (session_make "allow-deny" []) "go");
                 ""
               with error -> S.error_code_of_exn error
             in
             S.check (S.effects_snapshot effects = (if deny then 0 else 1) &&
                      (if deny then code = "AGENT_POLICY_DENIED" else code = ""))
               "manifest real allow/deny";
             ignore (A.close loaded);
             incr behavioral
           ) [false; true]
         end);
    incr count
  ) (S.array_field "cases" manifest);
  S.check (!count = 40) "manifest case count";
  let shared_fixture = S.configuration_fixture () in
  let scenarios = ref 0 in
  List.iter (fun item ->
    let base_document = match S.field "document" shared_fixture with Some value -> value | None -> Object [] in
    let servers = S.array_field "mcpServers" base_document in
    let server = match servers with first :: _ -> first | [] -> Object [] in
    let server =
      if S.has_key "required" item then
        S.merge_json server (Object [("required", match S.field "required" item with Some v -> v | None -> Null)])
      else server
    in
    let server =
      if S.has_key "inlineCommand" item then
        S.merge_json server (Object [("command", match S.field "inlineCommand" item with Some v -> v | None -> Null)])
      else server
    in
    let document = S.merge_json base_document (Object [("mcpServers", Array [server])]) in
    let binding_obj = S.mapping_or_empty (match S.field "binding" shared_fixture with Some value -> value | None -> Null) in
    let binding_id = S.string_field "id" binding_obj in
    let binding_value = S.string_field "binding" binding_obj in
    let binding_caps = S.string_array_field "capabilities" binding_obj in
    let mode = S.string_field "bindings" item in
    let planner id _binding =
      if mode = "absent" then raise T.Mcp_absent;
      let binding =
        if mode = "mismatched" then "mcp.other.v1" else binding_value
      in
      let capabilities =
        if mode = "missing-capability" then ["tools.list"] else binding_caps
      in
      { T.binding = { mcp_id = binding_id; mcp_binding = binding;
                      mcp_capabilities = capabilities };
        open_resource = None;
        close_resource = None; }
    in
    let capabilities =
      if S.has_key "hostCapabilities" item then S.string_array_field "hostCapabilities" item
      else ["final-tool-reauthorization"]
    in
    let scenario_bindings =
      S.base_bindings ~capabilities
        ~mcp_planner:planner ~supports_extension:(fun _ -> true)
        ~extension_installer:(S.default_installer ()) ()
    in
    let installed_contract =
      if S.has_key "installedContract" item then Some (S.string_field "installedContract" item)
      else None
    in
    let decision = ref "accepted" in
    let skipped = ref [] in
    (try
       let handle = A.assemble_bytes ?installed_contract (encode_json document) scenario_bindings in
       skipped := handle.T.report.T.skipped_mcp_servers;
       ignore (A.close handle)
     with
     | T.Config_error rejection ->
         begin match T.primary_code rejection with
         | "CONFIG_SCHEMA_INVALID" -> decision := "schema-denied"
         | "CONFIG_CONTRACT_UNSUPPORTED" -> decision := "contract-denied"
         | "CONFIG_CAPABILITY_UNSUPPORTED" -> decision := "capability-denied"
         | _ -> decision := "binding-denied"
         end
     | error -> failwith ("unexpected scenario exception: " ^ Printexc.to_string error));
    let observed = Object [
      ("decision", String !decision);
      ("skipped", S.json_array !skipped);
    ] in
    let expected = match S.field "expect" item with Some value -> value | None -> Object [] in
    S.check (S.json_equal observed expected) (S.string_field "id" item);
    incr scenarios
  ) (S.array_field "cases" shared_fixture);
  S.check (!scenarios = 8) "configuration scenario count";
  let minimal = encode_json (S.minimal_document []) in
  let old_text = J.replace_all minimal "0.4.0" "0.3.0" in
  S.check (List.length (Praxo_portable_shared_validation.validate_text old_text false) = 0)
    "legacy 0.3.0 schema accepts 0.3.0 document";
  let legacy_model_calls = ref 0 in
  let legacy_bindings = {
    Praxo_portable_shared_config.model_factory = (fun _ _ ->
      incr legacy_model_calls; S.static_model "done");
    tool_factory = (fun name _ -> tool_make name name (fun arguments -> arguments));
    policy_factory = (fun _ -> S.allow_policy);
    capabilities = ["final-tool-reauthorization"];
    model_with_hints = None;
    extension_supported = None;
    extension_resolve = None;
    extension_plan = None;
    extension_install = None;
    extension_activate = None;
    extension_cleanup = None;
    mcp_server = None;
  } in
  let legacy_options =
    Praxo_portable_shared_config.load old_text legacy_bindings
      Praxo_portable_shared_config.default_options
  in
  S.check (!legacy_model_calls = 1) "legacy 0.3.0 loader accepts 0.3.0 document";
  ignore legacy_options;
  legacy_model_calls := 0;
  let legacy_rejected = ref false in
  (try
     ignore (Praxo_portable_shared_config.load minimal legacy_bindings
       Praxo_portable_shared_config.default_options)
   with
   | Praxo_portable_shared_config.Shared_error diagnostics ->
       List.iter (fun diagnostic ->
         if diagnostic.Praxo_portable_shared_validation.code = "CONFIG_CONTRACT_UNSUPPORTED" then
           legacy_rejected := true) diagnostics
   | _ -> ());
  S.check (!legacy_rejected && !legacy_model_calls = 0)
    "legacy 0.3.0 loader rejects 0.4.0 before model resolution";
  let new_rejected = ref false in
  (try
     ignore (A.assemble ~installed_contract:"0.3.0" old_text (manifest_bindings ()))
   with T.Config_error rejection ->
     if T.primary_code rejection = "CONFIG_CONTRACT_UNSUPPORTED" then new_rejected := true);
  S.check !new_rejected "new 0.4.0 loader rejects legacy contract";
  Printf.printf "SPEC04 config manifest=%d scenarios=%d manifest allow/deny runs=%d legacy-isolation=1 passed\n"
    !count !scenarios !behavioral
