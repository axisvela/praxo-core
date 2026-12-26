open Praxo_core
module J = Praxo_contract04_json
module L = Praxo_contract04_lifecycle
module T = Praxo_contract04_config_types
module A = Praxo_contract04_config_assembly
module V = Praxo_contract04_config_validate
module S = Praxo_spec04_support

let mcp_plan binder_id binding_id ?open_resource ?close_resource () = {
  T.binding = {
    mcp_id = binder_id;
    mcp_binding = binding_id;
    mcp_capabilities = ["tools.list"; "tools.call"];
  };
  open_resource;
  close_resource;
}

let lifecycle_suite () =
  let tests = ref 0 in
  let base_host ?(log = None) ?(capabilities = ["final-tool-reauthorization"]) () =
    S.base_bindings
      ~capabilities
      ~supports_extension:(fun _ -> true)
      ~extension_installer:(S.default_installer ?log ())
      ()
  in
  let expect_config_error thunk =
    try
      ignore (thunk ());
      failwith "expected Config_error"
    with
    | T.Config_error rejection -> rejection
    | error -> failwith ("unexpected exception: " ^ Printexc.to_string error)
  in

  let log = S.make_event_log () in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> S.log_event log "open:a"; S.resource "a")
      ~close_resource:(fun res -> S.log_event log ("close:" ^ res.T.resource_label)) () in
  let plan_b = mcp_plan "b.v1" "mcp.b.v1"
      ~open_resource:(fun () ->
        S.log_event log "open:b";
        raise (T.Partial_resource (S.resource "b")))
      ~close_resource:(fun res ->
        S.log_event log ("close:" ^ res.T.resource_label);
        failwith "close failed") () in
  let bindings = base_host ~log:(Some log) () in
  let bindings = { bindings with T.mcp_servers = [("mcp.a.v1", plan_a); ("mcp.b.v1", plan_b)] } in
  let rejection = expect_config_error (fun () ->
    A.assemble (encode_json (S.with_servers ["a"; "b"])) bindings) in
  S.check (T.primary_code rejection = "CONFIG_BINDING_UNRESOLVED") "partial primary code";
  S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_CLEANUP_FAILED")
             rejection.T.cleanup_diagnostics) "primary preserved through rollback failure";
  S.check (S.log_events log = ["open:a"; "open:b"; "close:b"; "close:a"])
    ("partial rollback events " ^ String.concat "," (S.log_events log));
  ignore (L.cleanup_failed);
  incr tests;

  let log = S.make_event_log () in
  let document = S.with_servers ["a"; "b"] in
  let ext_document = S.merge_json document (Object [
    ("extensions", Array [Object [("id", String "middleware.test.v1")]]);
  ]) in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> S.log_event log "open:a"; S.resource "a")
      ~close_resource:(fun res -> S.log_event log ("close:" ^ res.T.resource_label)) () in
  let plan_b = mcp_plan "b.v1" "mcp.b.v1"
      ~open_resource:(fun () -> S.log_event log "open:b"; S.resource "b")
      ~close_resource:(fun res -> S.log_event log ("close:" ^ res.T.resource_label)) () in
  let bindings = base_host ~log:(Some log) () in
  let bindings = {
    bindings with
    T.mcp_servers = [("mcp.a.v1", plan_a); ("mcp.b.v1", plan_b)];
    extension_installer = Some (S.default_installer ~log ~fail_activate:true ());
  } in
  let rejection = expect_config_error (fun () ->
    A.assemble (encode_json ext_document) bindings) in
  S.check (T.primary_code rejection = "CONFIG_EXTENSION_UNRESOLVED") "activation primary code";
  S.check (S.log_events log = [
    "plan:middleware.test.v1"; "verify:middleware.test.v1";
    "open:a"; "open:b"; "install:middleware.test.v1";
    "activate:middleware.test.v1"; "cleanup:middleware.test.v1";
    "close:b"; "close:a"
  ]) ("extension events " ^ String.concat "," (S.log_events log));
  incr tests;

  let log = S.make_event_log () in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> S.log_event log "open:a"; S.resource "a")
      ~close_resource:(fun _ -> ()) () in
  let plan_b = mcp_plan "b.v1" "mcp.b.v1"
      ~open_resource:(fun () -> S.log_event log "open:b"; S.resource "b")
      ~close_resource:(fun _ -> ()) () in
  let bindings = base_host ~log:(Some log) () in
  let bindings = {
    bindings with
    T.mcp_servers = [("mcp.a.v1", plan_a); ("mcp.b.v1", plan_b)];
    supports_extension = Some (fun _ -> false);
  } in
  let rejection = expect_config_error (fun () ->
    A.assemble (encode_json ext_document) bindings) in
  S.check (T.primary_code rejection = "CONFIG_EXTENSION_UNSUPPORTED") "preflight missing extension";
  S.check (S.log_events log = []) "no transports opened before complete preflight";
  incr tests;

  let log = S.make_event_log () in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> S.log_event log "open:a"; S.resource "a")
      ~close_resource:(fun res -> S.log_event log ("close:" ^ res.T.resource_label)) () in
  let plan_b = mcp_plan "b.v1" "mcp.b.v1" () in
  let bindings = base_host ~log:(Some log) () in
  let bindings = {
    bindings with
    T.mcp_servers = [("mcp.a.v1", plan_a); ("mcp.b.v1", plan_b)];
  } in
  let handle = A.assemble (encode_json (S.with_servers ["a"; "b"])) bindings in
  S.check (String.length handle.T.revision = 64 &&
           String.length handle.T.definition_digest = 64) "run revision pinned";
  S.check ((A.run handle (session_make "revision" []) "go").result_output = "done")
    "assembly runs";
  ignore (A.close handle);
  ignore (A.release handle);
  ignore (A.dispose handle);
  S.check (S.log_events log = ["open:a"; "close:a"])
    ("borrowed untouched; repeated release closes once " ^ String.concat "," (S.log_events log));
  let closed_code = S.policy_error_or_code (fun () ->
    ignore (A.run handle (session_make "closed" []) "go")) in
  S.check (closed_code = "AGENT_INVALID_OPTIONS") "released handle cannot run";
  incr tests;

  let log = S.make_event_log () in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> Unix.sleepf 0.04; S.resource "late")
      ~close_resource:(fun res -> S.log_event log ("late-close:" ^ res.T.resource_label)) () in
  let bindings = base_host () in
  let bindings = { bindings with T.mcp_servers = [("mcp.a.v1", plan_a)] } in
  let rejection = expect_config_error (fun () ->
    A.assemble ~open_timeout:0.005 ~cleanup_timeout:0.005
      (encode_json (S.with_servers ["a"])) bindings) in
  S.check (T.primary_code rejection = "CONFIG_BINDING_UNRESOLVED") "open timeout primary";
  S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_CLEANUP_INCOMPLETE")
             rejection.T.cleanup_diagnostics) "bounded open and cleanup timeout";
  S.check (S.log_events log = ["late-close:late"])
    ("late owned resource reaped once " ^ String.concat "," (S.log_events log));
  incr tests;

  let log = S.make_event_log () in
  let plan_a = mcp_plan "a.v1" "mcp.a.v1"
      ~open_resource:(fun () -> S.resource "a")
      ~close_resource:(fun _ -> S.log_event log "close"; raise L.Cleanup_timeout) () in
  let bindings = base_host () in
  let bindings = { bindings with T.mcp_servers = [("mcp.a.v1", plan_a)] } in
  let handle = A.assemble ~open_timeout:1.0 ~cleanup_timeout:0.005
      (encode_json (S.with_servers ["a"])) bindings in
  let diags1 = A.close handle in
  S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_CLEANUP_INCOMPLETE") diags1)
    "bounded teardown diagnostics";
  let diags2 = A.close handle in
  S.check (List.length diags1 = List.length diags2) "cached teardown diagnostics";
  S.check (S.log_events log = ["close"]) "timed out close never duplicated";
  incr tests;

  let original = ref 0 in
  let replaced = ref 0 in
  let current =
    ref (tool_make "read" "" (fun _ -> incr original; String "old"))
  in
  let model, _calls, _history, _requests = S.one_tool_model "read" in
  let bindings = S.base_bindings
      ~model
      ~tool:(fun _ _ -> !current)
      ~supports_extension:(fun _ -> true)
      ~extension_installer:(S.default_installer ()) () in
  let frozen = A.assemble (encode_json (S.minimal_document ["read"])) bindings in
  current := tool_make "read" "" (fun _ -> incr replaced; String "new");
  ignore (A.run frozen (session_make "frozen" []) "go");
  S.check (!original = 1 && !replaced = 0) "assembly-time tool identity snapshot";
  ignore (A.close frozen);
  incr tests;

  List.iter (fun field_name ->
    List.iter (fun token ->
      let document = S.minimal_document [] in
      let raw = encode_json document in
      let injected =
        if field_name = "maxSteps" then
          J.replace_all raw "\"governance\":"
            ("\"limits\":{\"maxSteps\":" ^ token ^ "},\"governance\":")
        else
          J.replace_all raw "\"adapter\":"
            ("\"timeoutMs\":" ^ token ^ ",\"adapter\":")
      in
      let diagnostics = V.validate_contract04 injected in
      S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_SCHEMA_INVALID") diagnostics)
        ("strict numeric " ^ field_name ^ "/" ^ token)
    ) ["true"; "0"; "-1"; "1.5"; "2147483648"]
  ) ["maxSteps"; "timeoutMs"];
  List.iter (fun token ->
    let document = S.minimal_document [] in
    let raw = encode_json document in
    let injected = J.replace_all raw "\"agent\":"
        ("\"extensions\":[{\"id\":\"middleware.test.v1\",\"config\":{\"nested\":[" ^
         token ^ "]}],\"agent\":") in
    let diagnostics = V.validate_contract04 injected in
    S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_JSON_INVALID") diagnostics)
      ("nested invalid numeric token " ^ token)
  ) ["NaN"; "Infinity"; "-Infinity"; "1e999"; "999999999999999999999999"];
  let oversized_text = String.make (1 lsl 20) ' ' ^ " " in
  let oversized = V.validate_contract04 oversized_text in
  S.check (List.exists (fun d -> d.Praxo_contract04_diag.code = "CONFIG_JSON_TOO_LARGE") oversized)
    "bounded UTF-8 input";
  incr tests;

  Printf.printf "SPEC04 config lifecycle/strictness tests=%d passed\n" !tests
