open Praxo_core

type parent = {
  mutable parent_link : parent option;
  mutable depth_value : int;
  mutable tool_names : string list;
  mutable delegable : string list;
  mutable denied : string list;
  mutable policies : policy_hook list;
  policy_error : bool;
  mutable cancelled : bool;
}

type admission = {
  outcome : string;
  admitted_parent : parent option;
}

type reservation = {
  reservation_node : parent;
  reservation_unit : string;
  reservation_tool : string;
  reservation_action : agent_action option;
  reservation_identity : string;
}

type reservation_result = {
  reservation_outcome : string;
  reservation_value : reservation option;
}

type task_result = {
  task_result_state : string;
  task_result_value : run_result option;
  task_result_error : exn option;
}

type task = {
  task_node : parent;
  mutable task_state : string;
  mutable task_done : bool;
  mutable task_result : run_result option;
  mutable task_error : exn option;
  task_run : unit -> run_result;
}

type manager = {
  max_depth_value : int;
  limit_child_runs : int;
  limit_model_calls : int;
  limit_tool_calls : int;
  mutable consumed_child_runs : int;
  mutable consumed_model_calls : int;
  mutable consumed_tool_calls : int;
  root_value : parent;
  frozen_tools : (string * tool) list;
  mutable all_nodes : parent list;
  identities : (string, unit) Hashtbl.t;
  reservations : (string, reservation) Hashtbl.t;
  used_reservations : (string, unit) Hashtbl.t;
  mutable effects_value : int;
  mutable sequence : int;
  workers : int;
  queue_capacity : int;
  mutable queue : task list;
  mutable tasks : task list;
  mutable active : int;
  mutable paused : bool;
}

let depth node = node.depth_value
let tools node = node.tool_names
let is_cancelled_node node = node.cancelled

let has_node manager node =
  List.exists (fun item -> item == node) manager.all_nodes

let limits manager =
  [("childRuns", manager.limit_child_runs);
   ("modelCalls", manager.limit_model_calls);
   ("toolCalls", manager.limit_tool_calls)]

let consumed manager =
  [("childRuns", manager.consumed_child_runs);
   ("modelCalls", manager.consumed_model_calls);
   ("toolCalls", manager.consumed_tool_calls)]

let consumed_of manager unit =
  match unit with
  | "childRuns" -> manager.consumed_child_runs
  | "modelCalls" -> manager.consumed_model_calls
  | "toolCalls" -> manager.consumed_tool_calls
  | _ -> 0

let limit_of manager unit =
  match unit with
  | "childRuns" -> manager.limit_child_runs
  | "modelCalls" -> manager.limit_model_calls
  | "toolCalls" -> manager.limit_tool_calls
  | _ -> 0

let increment_consumed manager unit =
  match unit with
  | "childRuns" -> manager.consumed_child_runs <- manager.consumed_child_runs + 1
  | "modelCalls" -> manager.consumed_model_calls <- manager.consumed_model_calls + 1
  | "toolCalls" -> manager.consumed_tool_calls <- manager.consumed_tool_calls + 1
  | _ -> ()

let effects manager = manager.effects_value
let root manager = manager.root_value
let max_depth manager = manager.max_depth_value

let frozen_tool manager name =
  match List.assoc_opt name manager.frozen_tools with
  | Some tool -> Some tool
  | None -> None

let reservation_unit reservation = reservation.reservation_unit
let reservation_tool reservation = reservation.reservation_tool

let task_parent task = task.task_node
let task_state task = task.task_state
let task_done task = task.task_done
let task_result_value task = task.task_result
let task_error task = task.task_error
