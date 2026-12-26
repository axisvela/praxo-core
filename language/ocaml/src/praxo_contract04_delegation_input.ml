open Praxo_core

let forbidden_reset_keys =
  ["depth"; "maxDepth"; "limits"; "ledger"; "allowNoPolicy"; "policy"]

let compare_strings = compare

let unique_sorted_names values =
  let seen = Hashtbl.create 8 in
  let collected = ref [] in
  List.iter (fun value ->
    if not (Hashtbl.mem seen value) then begin
      Hashtbl.add seen value ();
      collected := value :: !collected
    end) values;
  List.sort compare_strings !collected

let intersect_names left right =
  let seen = Hashtbl.create 8 in
  let collected = ref [] in
  List.iter (fun value ->
    if List.mem value right && not (Hashtbl.mem seen value) then begin
      Hashtbl.add seen value ();
      collected := value :: !collected
    end) left;
  List.sort compare_strings !collected

let json_string_array = function
  | Array items ->
      List.filter_map (function String text -> Some text | _ -> None) items
  | _ -> []

let portable_int_field value label =
  match Praxo_contract04_json.portable_int value with
  | Some number -> number
  | None -> raise_core "AGENT_INVALID_OPTIONS" ("invalid portable integer: " ^ label)

let reject_delegation outcome unit =
  let code =
    match outcome with
    | "scope-denied" ->
        if unit = "childRuns" then "AGENT_INVALID_OPTIONS" else "AGENT_TOOL_NOT_ALLOWED"
    | "policy-denied" -> "AGENT_POLICY_DENIED"
    | "policy-error" -> "POLICY_ERROR"
    | "cancelled" -> "AGENT_CANCELLED"
    | "budget-denied" ->
        if unit = "modelCalls" then "AGENT_MODEL_CALL_LIMIT"
        else if unit = "toolCalls" then "AGENT_TOOL_CALL_LIMIT"
        else "AGENT_INVALID_OPTIONS"
    | _ -> "AGENT_INVALID_OPTIONS"
  in
  raise_core code ("governed delegation " ^ outcome)

let rec copy_json = function
  | Object fields -> Object (List.map (fun (key, value) -> (key, copy_json value)) fields)
  | Array items -> Array (List.map copy_json items)
  | value -> value

type parse_limits_error = string
