open Praxo_core
open Praxo_portable_shared_validation

type model_hints = {
  hints_base_url : string;
  hints_credential_env : string;
  hints_timeout_ms : int;
}

type extension_plan = {
  plan_id : string;
  plan_version : string;
  plan_digest : string;
  plan_permissions : string list;
}

type mcp_server_binding = {
  mcp_id : string;
  mcp_binding : string;
  mcp_capabilities : string list;
}

type bindings = {
  model_factory : string -> string -> model;
  tool_factory : string -> string -> tool;
  policy_factory : string -> policy_hook;
  capabilities : string list;
  model_with_hints : (string -> string -> model_hints -> model) option;
  extension_supported : (string -> bool) option;
  extension_resolve : (string -> json -> bool) option;
  extension_plan : (string -> json -> extension_plan) option;
  extension_install : (extension_plan -> unit) option;
  extension_activate : (extension_plan -> unit) option;
  extension_cleanup : (extension_plan -> unit) option;
  mcp_server : (string -> string -> mcp_server_binding option) option;
}

type load_options = {
  max_steps_ceiling : int;
  host_allow_no_policy : bool;
}

exception Shared_error of diagnostic list

let default_options = { max_steps_ceiling = 0; host_allow_no_policy = false }

let fail stage code path = raise (Shared_error [diag stage code path])

let fail_all diagnostics = raise (Shared_error diagnostics)

let extension_required extension =
  match field "required" extension with Some (Bool value) -> value | _ -> true

let extension_payload extension =
  match field "config" extension with Some value -> value | None -> Object []

type pending_extension = {
  pending_id : string;
  pending_payload : json;
  pending_plan : extension_plan option;
}

let collect_extension bindings extension =
  let identifier = text_at "id" extension in
  let required = extension_required extension in
  let payload = extension_payload extension in
  match bindings.extension_plan with
  | Some plan_of ->
      begin
        match (try Some (plan_of identifier payload) with _ -> None) with
        | None ->
            if required then
              fail "semantics" "CONFIG_EXTENSION_UNSUPPORTED" "extensions";
            None
        | Some plan ->
            if plan.plan_id <> identifier then
              fail "binding" "CONFIG_EXTENSION_UNRESOLVED" "extensions";
            Some { pending_id = identifier; pending_payload = payload;
                   pending_plan = Some plan }
      end
  | None ->
      let supported =
        match bindings.extension_supported with
        | Some supports -> supports identifier
        | None -> false
      in
      if not supported then begin
        if required then
          fail "semantics" "CONFIG_EXTENSION_UNSUPPORTED" "extensions";
        None
      end else
        Some { pending_id = identifier; pending_payload = payload;
               pending_plan = None }

let cleanup_extensions bindings plans =
  match bindings.extension_cleanup with
  | None -> ()
  | Some cleanup -> List.iter cleanup (List.rev plans)

let run_extensions bindings pending =
  let activated = ref [] in
  List.iter
    (fun entry ->
      match entry.pending_plan with
      | Some plan ->
          begin
            match bindings.extension_install, bindings.extension_activate with
            | Some install, Some activate ->
                (try install plan with _ ->
                   cleanup_extensions bindings !activated;
                   fail "binding" "CONFIG_EXTENSION_UNRESOLVED" "extensions");
                (try activate plan with _ ->
                   activated := plan :: !activated;
                   cleanup_extensions bindings !activated;
                   fail "binding" "CONFIG_EXTENSION_UNRESOLVED" "extensions");
                activated := plan :: !activated
            | _ -> fail "binding" "CONFIG_EXTENSION_UNRESOLVED" "extensions"
          end
      | None ->
          match bindings.extension_resolve with
          | Some resolve when not (resolve entry.pending_id entry.pending_payload) ->
              fail "binding" "CONFIG_EXTENSION_UNRESOLVED" "extensions"
          | _ -> ())
    pending

let load text bindings options =
  let parsed = parse_text text in
  if parsed.diagnostics <> [] then fail_all parsed.diagnostics;
  let root = parsed.root in
  let validation = validate_document root options.host_allow_no_policy in
  if validation <> [] then fail_all validation;
  if text_at "contractVersion" root <> "0.3.0" then
    fail "assembly" "CONFIG_CONTRACT_UNSUPPORTED" "contractVersion";
  let agent =
    match field "agent" root with
    | Some agent -> agent
    | None -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent"
  in
  let steps =
    match field "limits" agent with
    | Some limits ->
        begin match int_at "maxSteps" limits with
        | Some value -> value
        | None -> 8
        end
    | None -> 8
  in
  if options.max_steps_ceiling > 0 && steps > options.max_steps_ceiling then
    fail "assembly" "CONFIG_MAX_STEPS_CEILING" "agent.limits.maxSteps";
  (match field "requirements" agent with
   | Some (Array requirements) ->
       List.iter
         (fun requirement ->
           match requirement with
           | String value when List.mem value bindings.capabilities -> ()
           | _ -> fail "assembly" "CONFIG_CAPABILITY_UNSUPPORTED" "agent.requirements")
         requirements
   | _ -> ());
  (match field "mcpServers" root with
   | Some (Array servers) ->
       List.iter
         (fun server ->
           let identifier = text_at "id" server in
           let binding = text_at "binding" server in
           let required =
             match field "required" server with
             | Some (Bool value) -> value
             | _ -> true
           in
           let instance =
             match bindings.mcp_server with
             | Some factory -> factory identifier binding
             | None -> None
           in
           match instance with
           | Some value
             when value.mcp_id = identifier && value.mcp_binding = binding ->
               let missing =
                 match field "capabilities" server with
                 | Some (Array capabilities) ->
                     List.exists
                       (function
                         | String capability ->
                             not (List.mem capability value.mcp_capabilities)
                         | _ -> true)
                       capabilities
                 | _ -> false
               in
               if missing && required then
                 fail "binding" "CONFIG_BINDING_UNRESOLVED"
                   "mcpServers.capabilities"
           | _ ->
               if required then
                 fail "binding" "CONFIG_BINDING_UNRESOLVED" "mcpServers")
         servers
   | _ -> ());
  let pending_extensions =
    match field "extensions" root with
    | Some (Array extensions) -> List.filter_map (collect_extension bindings) extensions
    | _ -> []
  in
  let model_node =
    match field "model" agent with
    | Some node -> node
    | None -> fail "assembly" "CONFIG_BINDING_UNRESOLVED" "agent.model"
  in
  let hints = {
    hints_base_url = text_at "baseUrl" model_node;
    hints_credential_env =
      (match field "credentials" model_node with
       | Some credentials -> text_at "apiKeyEnv" credentials
       | None -> "");
    hints_timeout_ms =
      (match int_at "timeoutMs" model_node with Some value -> value | None -> 0);
  } in
  let model =
    match bindings.model_with_hints with
    | Some factory ->
        factory (text_at "adapter" model_node) (text_at "model" model_node) hints
    | None ->
        bindings.model_factory (text_at "adapter" model_node) (text_at "model" model_node)
  in
  let declared =
    match field "tools" agent with
    | Some (Array tools) -> tools
    | _ -> []
  in
  let binding_by_name =
    List.map (fun tool -> (text_at "name" tool, text_at "binding" tool)) declared
  in
  let governance =
    match field "governance" agent with
    | Some value -> value
    | None -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent.governance"
  in
  let scope =
    match field "toolScope" governance with
    | Some value -> value
    | None -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent.governance.toolScope"
  in
  let allowed =
    match text_at "mode" scope with
    | "none" -> []
    | "named" ->
        begin match field "names" scope with
        | Some (Array names) ->
            List.filter_map
              (function String value -> Some value | _ -> None)
              names
        | _ -> []
        end
    | "all-registered" -> List.map fst binding_by_name
    | _ -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent.governance.toolScope"
  in
  let tools =
    List.map
      (fun name ->
        let binding = match List.assoc_opt name binding_by_name with Some value -> value | None -> "" in
        bindings.tool_factory name binding)
      allowed
  in
  let policy_node =
    match field "policy" governance with
    | Some value -> value
    | None -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent.governance.policy"
  in
  let policy =
    match text_at "mode" policy_node with
    | "required" -> Some (bindings.policy_factory (text_at "binding" policy_node))
    | "none" ->
        if options.host_allow_no_policy then None
        else fail "semantics" "CONFIG_POLICY_NOT_PERMITTED" "agent.governance.policy"
    | _ -> fail "assembly" "CONFIG_SCHEMA_INVALID" "agent.governance.policy"
  in
  run_extensions bindings pending_extensions;
  let base = agent_options model in
  { base with
    agent_tools = tools;
    agent_max_steps = steps;
    agent_allowed_tools = allowed;
    agent_action_policy = policy;
    agent_require_policy = (match policy with Some _ -> true | None -> false);
    agent_require_tool_scope = allowed <> [] }
