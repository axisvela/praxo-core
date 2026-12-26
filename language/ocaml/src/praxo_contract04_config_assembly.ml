open Praxo_core
module J = Praxo_contract04_json
module L = Praxo_contract04_lifecycle
module T = Praxo_contract04_config_types
module V = Praxo_contract04_config_validate
module P = Praxo_contract04_config_preflight

let refusal ?(stage = "binding") ?(path = []) code =
  T.make_rejection
    [Praxo_contract04_diag.make ~path stage code
       "candidate preparation rejected the definition or host binding"]

let cancelled cancel_fn =
  match cancel_fn with
  | None -> false
  | Some predicate -> (try predicate () with _ -> true)

let assemble_bytes ?(host_allow_no_policy = false) ?(allow_no_policy = false)
    ?installed_contract ?(max_steps_ceiling = 0)
    ?(open_timeout = 5.0) ?(cleanup_timeout = 1.0)
    ?clock ?cancelled_flag bytes bindings =
  let failure_cleanup = ref [] in
  let revision = Praxo_contract04_sha256.hex bytes in
  let lifetime =
    match L.create_lifetime ?clock ~open_timeout ~cleanup_timeout
      ~cancelled:(fun () -> cancelled cancelled_flag) () with
    | Ok value -> value
    | Error _ -> raise (T.Config_error (refusal "CONFIG_BINDING_UNRESOLVED"))
  in
  let report = T.make_report ~revision (fun () -> L.release lifetime) in
  let fail rejection = raise (T.Config_error rejection) in
  try
    if String.length bytes > J.max_input_bytes then
      fail (T.make_rejection
        [Praxo_contract04_diag.make "parse" "CONFIG_JSON_TOO_LARGE" "input limit exceeded"]);
    let document =
      match J.parse_object_traced bytes with
      | Ok (value, _) -> value
      | Error code ->
          fail (T.make_rejection
            [Praxo_contract04_diag.make "parse" code "invalid configuration JSON"])
    in
    let effective_no_policy = host_allow_no_policy || allow_no_policy in
    let diagnostics = V.validate_document ~host_allow_no_policy:effective_no_policy document in
    if diagnostics <> [] then fail (T.make_rejection diagnostics);
    let expected_contract =
      match installed_contract with
      | Some value -> value
      | None -> V.supported_contract
    in
    if expected_contract <> V.supported_contract ||
       J.string_field "contractVersion" document <> Some expected_contract then
      fail (T.make_rejection
        [Praxo_contract04_diag.make ~path:["contractVersion"] "semantics"
           "CONFIG_CONTRACT_UNSUPPORTED"
           "execution contract is not supported by this implementation"]);
    if cancelled cancelled_flag then
      fail (T.make_rejection [Praxo_contract04_diag.make "binding" "CONFIG_BINDING_UNRESOLVED" ""]);
    let plan =
      P.preflight document bindings report
        ~max_steps_ceiling ~host_allow_no_policy:effective_no_policy
    in
    let mcp_resources = ref [] in
    List.iter (fun entry ->
      match entry.P.open_resource with
      | None -> ()
      | Some open_fn ->
          if cancelled cancelled_flag then fail (refusal ~path:entry.P.path "CONFIG_BINDING_UNRESOLVED");
          let opened = ref None in
          let make_transport resource =
            let close_fn =
              match entry.P.close_resource with
              | None -> None
              | Some close_resource -> Some (fun _ctx -> close_resource resource)
            in
            { L.name = entry.P.server_id; close_fn }
          in
          let result =
            L.open_transport lifetime entry.P.path (fun () ->
              try
                let resource = open_fn () in
                opened := Some resource;
                Some (make_transport resource)
              with T.Partial_resource resource ->
                raise (L.Partial_open (make_transport resource)))
          in
          (match result with
           | Ok _ ->
               (match !opened with
                | Some resource ->
                    mcp_resources := !mcp_resources @ [(entry.P.server_id, resource)]
                | None -> ())
           | Error diagnostic ->
               fail (T.make_rejection [diagnostic]))
    ) plan.P.mcp_entries;
    (match plan.P.installer with
     | None -> ()
     | Some installer ->
         List.iter (fun item ->
           if cancelled cancelled_flag then
             fail (refusal ~path:["extensions"] "CONFIG_BINDING_UNRESOLVED");
           let extension_plan = item.P.extension_plan in
           let installed = ref None in
           L.own lifetime ["extensions"] (fun _ctx ->
             match !installed with
             | Some resource -> installer.T.cleanup resource
             | None -> ());
           let installed_resource =
             try installer.T.install extension_plan
             with _ -> raise (T.Config_error (refusal ~path:["extensions"] "CONFIG_EXTENSION_UNRESOLVED"))
           in
           installed := Some installed_resource;
           (try installer.T.activate installed_resource
            with _ -> raise (T.Config_error (refusal ~path:["extensions"] "CONFIG_EXTENSION_UNRESOLVED")));
           report.T.extensions <- report.T.extensions @ [extension_plan.T.plan_id]
         ) plan.P.extensions);
    if cancelled cancelled_flag then
      fail (T.make_rejection [Praxo_contract04_diag.make "binding" "CONFIG_BINDING_UNRESOLVED" ""]);
    let base = {
      (agent_options plan.P.model) with
      agent_tools = plan.P.tools;
      agent_max_steps = plan.P.max_steps;
      agent_allowed_tools = plan.P.scope_names;
      agent_action_policy = plan.P.policy;
      agent_require_policy = plan.P.policy <> None;
      agent_require_tool_scope = false;
    } in
    let options = {
      (Praxo_candidate.options plan.P.model) with
      base;
      scope = Some plan.P.scope_names;
      allow_no_policy = plan.P.policy = None;
      allow_all_tools = false;
    } in
    let definition_digest = Praxo_contract04_sha256.hex (J.encode document) in
    {
      T.options;
      report;
      revision;
      definition_digest;
      mcp_resources = !mcp_resources;
      closed = false;
    }
  with
  | T.Config_error rejection ->
      let cleanup = L.release lifetime in
      failure_cleanup := cleanup;
      raise (T.Config_error {
        diagnostics = rejection.T.diagnostics @ cleanup;
        cleanup_diagnostics = cleanup;
        report = Some report;
      })
  | _ ->
      let cleanup = L.release lifetime in
      failure_cleanup := cleanup;
      raise (T.Config_error {
        diagnostics = [Praxo_contract04_diag.make ~path:["agent"] "binding"
          "CONFIG_ASSEMBLY_FAILED" "candidate preparation failed"] @ cleanup;
        cleanup_diagnostics = cleanup;
        report = Some report;
      })

let assemble ?(host_allow_no_policy = false) ?(allow_no_policy = false)
    ?installed_contract ?(max_steps_ceiling = 0)
    ?(open_timeout = 5.0) ?(cleanup_timeout = 1.0)
    ?clock ?cancelled_flag text bindings =
  assemble_bytes ~host_allow_no_policy ~allow_no_policy ?installed_contract
    ~max_steps_ceiling ~open_timeout ~cleanup_timeout ?clock ?cancelled_flag
    text bindings

let run handle session prompt =
  if handle.T.closed then
    raise_core "AGENT_INVALID_OPTIONS" "contract04 assembly handle is closed";
  Praxo_candidate.run handle.T.options session prompt

let close handle =
  handle.T.closed <- true;
  T.release_report handle.T.report

let release = close
let dispose = close
