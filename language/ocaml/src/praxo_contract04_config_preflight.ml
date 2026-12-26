open Praxo_core
module J = Praxo_contract04_json
module T = Praxo_contract04_config_types
module V = Praxo_contract04_config_validate

type mcp_entry = {
  server_id : string;
  path : string list;
  open_resource : (unit -> T.resource) option;
  close_resource : (T.resource -> unit) option;
}

type extension_item = {
  extension_plan : T.extension_plan;
}

type plan = {
  model : model;
  tools : tool list;
  policy : policy_hook option;
  scope_names : string list;
  max_steps : int;
  mcp_entries : mcp_entry list;
  installer : T.extension_installer option;
  extensions : extension_item list;
}

let map_or_empty value = if J.is_object value then value else Object []

let str_of obj key default =
  match J.string_field key obj with Some text -> text | None -> default

let refuse ?(stage = "binding") code path =
  raise (T.Config_error (T.make_rejection
    [Praxo_contract04_diag.make ~path:path stage code
       "candidate preparation rejected the definition or host binding"]))

let capability_supported bindings requirement =
  let supported = List.mem requirement bindings.T.capabilities in
  match bindings.T.supports_capability with
  | None -> supported
  | Some check -> (try check requirement with _ -> false)

let preflight_mcp document bindings report =
  let entries = ref [] in
  (match J.field "mcpServers" document with
  | Some (Array servers) ->
      List.iteri (fun index raw_server ->
        let server = map_or_empty raw_server in
        let id = str_of server "id" "" in
        let binding_id = str_of server "binding" "" in
        let required = match J.bool_field "required" server with Some v -> v | None -> true in
        let path = ["mcpServers"; string_of_int index] in
        let plan = ref None in
        let absent = ref false in
        (match bindings.T.mcp_planner with
         | Some planner ->
             (try
                plan := Some (planner id binding_id)
              with
              | T.Mcp_absent -> absent := true
              | _ -> refuse "CONFIG_BINDING_UNRESOLVED" path)
         | None ->
             let found =
               match List.assoc_opt binding_id bindings.T.mcp_servers with
               | Some value -> Some value
               | None -> List.assoc_opt id bindings.T.mcp_servers
             in
             (match found with
              | Some value -> plan := Some value
              | None -> absent := true));
        if !absent then begin
          if required then refuse "CONFIG_BINDING_UNRESOLVED" path;
          report.T.skipped_mcp_servers <- report.T.skipped_mcp_servers @ [id]
        end else begin
          let resolved = !plan in
          let valid_plan =
            match resolved with
            | Some candidate ->
                candidate.T.binding.T.mcp_id = id &&
                candidate.T.binding.T.mcp_binding = binding_id
            | None -> false
          in
          if not valid_plan then refuse "CONFIG_BINDING_UNRESOLVED" path;
          (match resolved with
           | Some candidate ->
               let capabilities = J.array_field "capabilities" server in
               List.iter (function
                 | String capability ->
                     if not (List.mem capability candidate.T.binding.T.mcp_capabilities) then
                       refuse "CONFIG_BINDING_UNRESOLVED" (path @ ["capabilities"])
                 | _ -> ()) capabilities;
               entries := !entries @ [{
                 server_id = id;
                 path;
                 open_resource = candidate.T.open_resource;
                 close_resource = candidate.T.close_resource;
               }];
               report.T.mcp_servers <- report.T.mcp_servers @ [id]
           | None -> ())
        end
      ) servers
  | _ -> ());
  !entries

let extension_supported bindings installer identifier =
  let supported = installer <> None in
  match bindings.T.supports_extension with
  | None -> supported
  | Some check -> (try check identifier with _ -> false)

let preflight_extensions document bindings report =
  let items = ref [] in
  (match J.field "extensions" document with
  | Some (Array extensions) when extensions <> [] ->
      let installer = bindings.T.extension_installer in
      List.iter (fun raw_ext ->
        let ext = map_or_empty raw_ext in
        let id = str_of ext "id" "" in
        let required = match J.bool_field "required" ext with Some v -> v | None -> true in
        if not (extension_supported bindings installer id) then begin
          if required then refuse ~stage:"semantics" "CONFIG_EXTENSION_UNSUPPORTED" ["extensions"];
          report.T.skipped_extensions <- report.T.skipped_extensions @ [id]
        end else begin
          let complete =
            match installer with
            | None -> false
            | Some _ -> true
          in
          if not complete then
            refuse "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED" ["extensions"];
          let installer_value = Option.get installer in
          let config_node = match J.field "config" ext with Some v -> v | None -> Object [] in
          let config_copy =
            if J.is_object config_node then config_node else Object []
          in
          let planned =
            try Some (installer_value.T.plan id config_copy) with _ -> None
          in
          match planned with
          | None ->
              if required then refuse ~stage:"semantics" "CONFIG_EXTENSION_UNSUPPORTED" ["extensions"]
              else report.T.skipped_extensions <- report.T.skipped_extensions @ [id]
          | Some plan ->
              if plan.T.plan_id <> id then
                refuse "CONFIG_EXTENSION_UNRESOLVED" ["extensions"];
              let verified =
                try installer_value.T.verify plan with _ -> false
              in
              if not verified then
                refuse "CONFIG_EXTENSION_UNRESOLVED" ["extensions"];
              items := !items @ [{ extension_plan = plan }]
        end
      ) extensions
  | _ -> ());
  !items

let resolve_tools bindings agent_spec =
  let tools_by_name = ref [] in
  let declared_names = ref [] in
  (match J.field "tools" agent_spec with
   | Some (Array items) ->
       List.iter (fun item ->
         let entry = map_or_empty item in
         let name = str_of entry "name" "" in
         let binding_id = str_of entry "binding" "" in
         let resolved =
           match bindings.T.tool with
           | None -> None
           | Some factory -> (try Some (factory name binding_id) with _ -> None)
         in
         match resolved with
         | Some tool when tool.tool_name = name ->
             tools_by_name := !tools_by_name @ [(name, tool)];
             declared_names := !declared_names @ [name]
         | _ -> refuse "CONFIG_BINDING_UNRESOLVED" ["agent"; "tools"]
       ) items
   | _ -> ());
  let tools =
    List.map snd (List.sort (fun (a, _) (b, _) -> compare a b) !tools_by_name)
  in
  (tools, !declared_names)

let fail_closed_policy inner action =
  try inner action with
  | Core_error _ as error -> raise error
  | _ -> raise_core "POLICY_ERROR" "policy backend unavailable"

let preflight document bindings report ~max_steps_ceiling ~host_allow_no_policy =
  let agent_spec = map_or_empty (match J.field "agent" document with Some v -> v | None -> Null) in
  let limits = map_or_empty (match J.field "limits" agent_spec with Some v -> v | None -> Null) in
  let max_steps =
    match J.field "maxSteps" limits with
    | Some value when Praxo_contract04_config_schema.is_portable_int value 1 ->
        (match J.portable_int value with Some n -> n | None -> 8)
    | _ -> 8
  in
  if max_steps_ceiling <> 0 then begin
    if max_steps_ceiling < 1 || max_steps_ceiling > 2_147_483_647 then
      refuse ~stage:"semantics" "CONFIG_HOST_LIMIT_INVALID" ["agent"; "limits"; "maxSteps"];
    if max_steps > max_steps_ceiling then
      refuse ~stage:"semantics" "CONFIG_LIMIT_EXCEEDS_CEILING" ["agent"; "limits"; "maxSteps"]
  end;
  let mcp_entries = preflight_mcp document bindings report in
  (match J.field "requirements" agent_spec with
   | Some (Array requirements) ->
       List.iter (function
         | String requirement ->
             if not (capability_supported bindings requirement) then
               refuse ~stage:"semantics" "CONFIG_CAPABILITY_UNSUPPORTED" ["agent"; "requirements"]
         | _ -> ()) requirements
   | _ -> ());
  let installer = bindings.T.extension_installer in
  let extensions = preflight_extensions document bindings report in
  let tools, declared_names = resolve_tools bindings agent_spec in
  let governance =
    map_or_empty (match J.field "governance" agent_spec with Some v -> v | None -> Null) in
  let policy_spec =
    map_or_empty (match J.field "policy" governance with Some v -> v | None -> Null) in
  let mode = str_of policy_spec "mode" "" in
  let policy =
    if mode = "required" then begin
      let binding_id = str_of policy_spec "binding" "" in
      let resolved =
        match bindings.T.policy with
        | None -> None
        | Some factory -> (try Some (factory binding_id) with _ -> None)
      in
      match resolved with
      | None -> refuse "CONFIG_BINDING_UNRESOLVED" ["agent"; "governance"; "policy"]
      | Some hook -> Some (fail_closed_policy hook)
    end else if not host_allow_no_policy then
      refuse ~stage:"semantics" "CONFIG_POLICY_NOT_PERMITTED"
        ["agent"; "governance"; "policy"; "mode"]
    else None
  in
  let model_spec =
    map_or_empty (match J.field "model" agent_spec with Some v -> v | None -> Null) in
  let credentials =
    map_or_empty (match J.field "credentials" model_spec with Some v -> v | None -> Null) in
  let hints = {
    T.base_url = str_of model_spec "baseUrl" "";
    credential_env = str_of credentials "apiKeyEnv" "";
    timeout_ms =
      (match J.field "timeoutMs" model_spec with
       | Some value when Praxo_contract04_config_schema.is_portable_int value 1 ->
           (match J.portable_int value with Some n -> n | None -> 0)
       | _ -> 0);
  } in
  let model =
    match bindings.T.model with
    | None -> None
    | Some factory ->
        (try Some (factory (str_of model_spec "adapter" "") (str_of model_spec "model" "") hints)
         with _ -> None)
  in
  let model = match model with Some value -> value | None ->
    refuse "CONFIG_BINDING_UNRESOLVED" ["agent"; "model"] in
  let scope_spec =
    map_or_empty (match J.field "toolScope" governance with Some v -> v | None -> Null) in
  let scope_names =
    match str_of scope_spec "mode" "" with
    | "named" ->
        List.filter_map (function String name -> Some name | _ -> None)
          (J.array_field "names" scope_spec)
    | "all-registered" -> declared_names
    | _ -> []
  in
  { model; tools; policy; scope_names; max_steps; mcp_entries; installer; extensions }
