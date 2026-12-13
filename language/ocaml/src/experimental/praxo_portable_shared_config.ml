open Praxo_core
open Praxo_portable_shared_validation

type bindings = {
  model_factory : string -> string -> model;
  tool_factory : string -> string -> tool;
  policy_factory : string -> policy_hook;
  capabilities : string list;
}

type load_options = {
  max_steps_ceiling : int;
  host_allow_no_policy : bool;
}

exception Shared_error of diagnostic list

let default_options = { max_steps_ceiling = 0; host_allow_no_policy = false }

let fail stage code path = raise (Shared_error [diag stage code path])

let fail_all diagnostics = raise (Shared_error diagnostics)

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
  let model_node =
    match field "model" agent with
    | Some node -> node
    | None -> fail "assembly" "CONFIG_BINDING_UNRESOLVED" "agent.model"
  in
  let model =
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
  let base = agent_options model in
  { base with
    agent_tools = tools;
    agent_max_steps = steps;
    agent_allowed_tools = allowed;
    agent_action_policy = policy;
    agent_require_policy = (match policy with Some _ -> true | None -> false);
    agent_require_tool_scope = allowed <> [] }
