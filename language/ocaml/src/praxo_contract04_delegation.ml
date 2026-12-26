open Praxo_core
module I = Praxo_contract04_delegation_input
module T = Praxo_contract04_delegation_types

let root = T.root
let limits = T.limits
let consumed = T.consumed
let effects = T.effects
let max_depth = T.max_depth
let depth = T.depth
let tools = T.tools
let is_cancelled_node = T.is_cancelled_node
let has_node = T.has_node

let with_lock manager thunk =
  ignore manager;
  thunk ()

let available_locked manager unit =
  let held = Hashtbl.fold (fun _ reservation count ->
    if reservation.T.reservation_unit = unit then count + 1 else count)
    manager.T.reservations 0
  in
  T.consumed_of manager unit + held < T.limit_of manager unit

let authorize_locked manager node_opt unit tool action =
  match node_opt with
  | None -> "parent-denied"
  | Some node when not (T.has_node manager node) -> "parent-denied"
  | Some node ->
      if node.T.cancelled then "cancelled"
      else if unit <> "modelCalls" && unit <> "toolCalls" then "unit-denied"
      else if unit = "toolCalls" && not (List.mem tool node.T.tool_names) then "scope-denied"
      else if node.T.policy_error then "policy-error"
      else if unit = "toolCalls" && List.mem tool node.T.denied then "policy-denied"
      else
        let authorize_one hook =
          let kind =
            match action with
            | Some value when value.action_kind <> "" -> value.action_kind
            | _ -> if unit = "modelCalls" then "model.generate" else "tool.invoke"
          in
          let session_id =
            match action with Some value -> value.action_session_id | None -> ""
          in
          let tool_name =
            if tool <> "" then tool
            else match action with Some value -> value.action_tool_name | None -> ""
          in
          let arguments =
            match action with
            | Some value -> I.copy_json value.action_arguments
            | None -> Object []
          in
          let owned = {
            action_kind = kind;
            action_session_id = session_id;
            action_tool_name = tool_name;
            action_arguments = arguments;
          } in
          try
            let decision = hook owned in
            if decision.decision_allowed then `Allowed else `Denied
          with _ -> `Error
        in
        let rec run = function
          | [] -> "allowed"
          | hook :: rest ->
              begin match authorize_one hook with
              | `Allowed -> run rest
              | `Denied -> "policy-denied"
              | `Error -> "policy-error"
              end
        in
        run node.T.policies

let authorize_code manager node_opt unit ?(tool = "") ?action () =
  with_lock manager (fun () ->
    authorize_locked manager node_opt unit tool action)

let admit_locked manager parent_opt tools identity denied_tools policy request =
  let forbidden =
    match request with
    | Object fields ->
        List.exists (fun (key, _) -> List.mem key I.forbidden_reset_keys) fields
    | _ -> false
  in
  if forbidden then { T.outcome = "reset-denied"; admitted_parent = None }
  else match parent_opt with
  | None -> { T.outcome = "parent-denied"; admitted_parent = None }
  | Some parent when not (T.has_node manager parent) ->
      { T.outcome = "parent-denied"; admitted_parent = None }
  | Some parent ->
      if parent.T.cancelled then { T.outcome = "cancelled"; admitted_parent = None }
      else
        let identifier =
          if identity = "" then begin
            manager.T.sequence <- manager.T.sequence + 1;
            "child-" ^ string_of_int manager.T.sequence
          end else identity
        in
        if Hashtbl.mem manager.T.identities identifier then
          { T.outcome = "identity-denied"; admitted_parent = None }
        else if parent.T.depth_value + 1 > manager.T.max_depth_value then
          { T.outcome = "depth-denied"; admitted_parent = None }
        else
          let names = I.unique_sorted_names tools in
          let allowed_scope = I.intersect_names parent.T.tool_names parent.T.delegable in
          if List.exists (fun name -> not (List.mem name allowed_scope)) names then
            { T.outcome = "scope-denied"; admitted_parent = None }
          else if not (available_locked manager "childRuns") then
            { T.outcome = "budget-denied"; admitted_parent = None }
          else begin
            T.increment_consumed manager "childRuns";
            let child_policies =
              parent.T.policies @ (match policy with Some hook -> [hook] | None -> [])
            in
            let child = {
              T.parent_link = Some parent;
              depth_value = parent.T.depth_value + 1;
              tool_names = names;
              delegable = I.intersect_names names parent.T.delegable;
              denied = I.unique_sorted_names (parent.T.denied @ denied_tools);
              policies = child_policies;
              policy_error = parent.T.policy_error;
              cancelled = false;
            } in
            manager.T.all_nodes <- manager.T.all_nodes @ [child];
            Hashtbl.add manager.T.identities identifier ();
            { T.outcome = "admitted"; admitted_parent = Some child }
          end

let admit manager parent_opt tools ?(identity = "") ?(denied_tools = [])
    ?policy ?(request = Object []) () =
  with_lock manager (fun () ->
    admit_locked manager parent_opt tools identity denied_tools policy request)

let reserve_locked manager parent_opt unit identity tool action =
  let auth = authorize_locked manager parent_opt unit tool action in
  if auth <> "allowed" then { T.reservation_outcome = auth; reservation_value = None }
  else if Hashtbl.mem manager.T.used_reservations identity then
    { T.reservation_outcome = "reservation-denied"; reservation_value = None }
  else if not (available_locked manager unit) then
    { T.reservation_outcome = "budget-denied"; reservation_value = None }
  else
    let saved_action =
      match action with
      | Some value -> Some { value with action_arguments = I.copy_json value.action_arguments }
      | None -> Some {
          action_kind = "";
          action_session_id = "";
          action_tool_name = "";
          action_arguments = Object [];
        }
    in
    let reservation = {
      T.reservation_node = (match parent_opt with Some node -> node | None ->
        raise_core "AGENT_INVALID_OPTIONS" "missing reservation owner");
      reservation_unit = unit;
      reservation_tool = tool;
      reservation_action = saved_action;
      reservation_identity = identity;
    } in
    Hashtbl.add manager.T.used_reservations identity ();
    Hashtbl.add manager.T.reservations identity reservation;
    { T.reservation_outcome = "reserved"; reservation_value = Some reservation }

let reserve manager parent_opt unit identity ?(tool = "") ?action () =
  with_lock manager (fun () ->
    reserve_locked manager parent_opt unit identity tool action)

let find_reservation manager target =
  let found = ref None in
  Hashtbl.iter (fun key item ->
    if !found = None && item == target then found := Some key
  ) manager.T.reservations;
  !found

let dispatch_locked manager target_opt =
  match target_opt with
  | None -> "reservation-denied"
  | Some target ->
      begin match find_reservation manager target with
      | None -> "reservation-denied"
      | Some key ->
          Hashtbl.remove manager.T.reservations key;
          let saved = target.T.reservation_node in
          let auth = authorize_locked manager (Some saved) target.T.reservation_unit
              target.T.reservation_tool target.T.reservation_action in
          if auth <> "allowed" then auth
          else begin
            T.increment_consumed manager target.T.reservation_unit;
            if target.T.reservation_unit = "toolCalls" then
              manager.T.effects_value <- manager.T.effects_value + 1;
            "dispatched"
          end
      end

let dispatch manager target_opt =
  with_lock manager (fun () -> dispatch_locked manager target_opt)

let release manager target_opt =
  with_lock manager (fun () ->
    match target_opt with
    | None -> "reservation-denied"
    | Some target ->
        begin match find_reservation manager target with
        | None -> "reservation-denied"
        | Some key ->
            Hashtbl.remove manager.T.reservations key;
            "released"
        end)

let call_locked manager parent_opt unit tool action =
  let key = "call-" ^ string_of_int (manager.T.sequence + 1) in
  manager.T.sequence <- manager.T.sequence + 1;
  let reserved = reserve_locked manager parent_opt unit key tool action in
  if reserved.T.reservation_outcome <> "reserved" then reserved.T.reservation_outcome
  else dispatch_locked manager reserved.T.reservation_value

let call manager parent_opt unit ?(tool = "") ?action () =
  with_lock manager (fun () -> call_locked manager parent_opt unit tool action)

let cancel manager parent_opt =
  with_lock manager (fun () ->
    match parent_opt with
    | None -> "parent-denied"
    | Some parent when not (T.has_node manager parent) -> "parent-denied"
    | Some parent ->
        List.iter (fun node ->
          let rec descends current =
            match current with
            | None -> false
            | Some candidate -> candidate == parent || descends candidate.T.parent_link
          in
          if descends (Some node) then node.T.cancelled <- true
        ) manager.T.all_nodes;
        let doomed = Hashtbl.fold (fun key item found ->
          if item.T.reservation_node.T.cancelled then key :: found else found)
          manager.T.reservations [] in
        List.iter (Hashtbl.remove manager.T.reservations) doomed;
        List.iter (fun task ->
          if task.T.task_node.T.cancelled && task.T.task_state = "queued" then begin
            task.T.task_state <- "cancelled";
            task.T.task_done <- true
          end
        ) manager.T.tasks;
        "cancelled")

let create ?(tools = []) ?(policies = []) ?(denied_tools = [])
    ?(policy_error = false) ?(workers = 1) ?(queue_capacity = 64)
    ~max_depth ~limits ~tool_names ~delegable ~ceiling () =
  let max_depth_value = I.portable_int_field max_depth "maxDepth" in
  let fields = match limits with Object entries -> entries | _ -> [] in
  let limit_names = ["childRuns"; "modelCalls"; "toolCalls"] in
  let valid_limits =
    List.length fields = 3 &&
    List.for_all (fun name -> List.mem_assoc name fields) limit_names
  in
  if not valid_limits then
    raise_core "AGENT_INVALID_OPTIONS" "three explicit budgets required";
  let limit_value name =
    match List.assoc_opt name fields with
    | Some value -> I.portable_int_field value name
    | None -> raise_core "AGENT_INVALID_OPTIONS" "three explicit budgets required"
  in
  let limit_child_runs = limit_value "childRuns" in
  let limit_model_calls = limit_value "modelCalls" in
  let limit_tool_calls = limit_value "toolCalls" in
  if workers < 1 || workers > 1024 || queue_capacity < 1 || queue_capacity > 2_147_483_647 then
    raise_core "AGENT_INVALID_OPTIONS" "invalid worker bound";
  let frozen = I.intersect_names tool_names ceiling in
  let frozen_tools =
    List.filter_map (fun (name, tool) ->
      if List.mem name frozen then Some (name, tool) else None)
      (List.map (fun tool -> (tool.tool_name, tool)) tools)
  in
  let root = {
    T.parent_link = None;
    depth_value = 0;
    tool_names = frozen;
    delegable = I.unique_sorted_names delegable;
    denied = I.unique_sorted_names denied_tools;
    policies;
    policy_error;
    cancelled = false;
  } in
  let identities = Hashtbl.create 16 in
  Hashtbl.add identities "root" ();
  {
    T.max_depth_value;
    limit_child_runs;
    limit_model_calls;
    limit_tool_calls;
    consumed_child_runs = 0;
    consumed_model_calls = 0;
    consumed_tool_calls = 0;
    root_value = root;
    frozen_tools;
    all_nodes = [root];
    identities;
    reservations = Hashtbl.create 16;
    used_reservations = Hashtbl.create 16;
    effects_value = 0;
    sequence = 0;
    workers;
    queue_capacity;
    queue = [];
    tasks = [];
    active = 0;
    paused = false;
  }

let create_from_config ?tools ?policies ?(workers = 1) ?(queue_capacity = 64) config =
  let tools_json = I.json_string_array (match Praxo_contract04_json.field "tools" config with Some v -> v | None -> Null) in
  let delegable = I.json_string_array (match Praxo_contract04_json.field "delegable" config with Some v -> v | None -> Null) in
  let ceiling = I.json_string_array (match Praxo_contract04_json.field "ceiling" config with Some v -> v | None -> Null) in
  let denied = I.json_string_array (match Praxo_contract04_json.field "deniedTools" config with Some v -> v | None -> Null) in
  let policy_error = match Praxo_contract04_json.bool_field "policyError" config with Some v -> v | None -> false in
  let max_depth = match Praxo_contract04_json.field "maxDepth" config with Some v -> v | None -> Null in
  let limits = match Praxo_contract04_json.field "limits" config with Some v -> v | None -> Null in
  create ~max_depth ~limits ~tool_names:tools_json ~delegable ~ceiling
    ?tools ?policies ~denied_tools:denied ~policy_error ~workers ~queue_capacity ()
