open Praxo_core
open Praxo_candidate_support
type model_middleware = model -> model
type tool_middleware = tool_invocation -> tool_invocation
type tool_result_observer = tool_invocation -> json -> exn option -> unit
type cleanup = run_result option -> exn option -> unit
type options = {
  base : agent_options;
  scope : string list option;
  allow_no_policy : bool;
  allow_all_tools : bool;
  tool_middleware : tool_middleware list;
  model_middleware : model_middleware list;
  on_tool_result : tool_result_observer option;
  cancellation : (unit -> bool) option;
  cleanups : cleanup list;
}
let options model = {
  base = agent_options model; scope = None; allow_no_policy = false;
  allow_all_tools = false; tool_middleware = []; model_middleware = [];
  on_tool_result = None; cancellation = None; cleanups = [];
}
let all_registered_tools candidate =
  { candidate with scope = Some (List.map (fun tool -> tool.tool_name) candidate.base.agent_tools) }
let allow_without_policy candidate = { candidate with allow_no_policy = true }
let allow_all_registered_tools candidate = { candidate with allow_all_tools = true }
let snapshot candidate =
  let base = candidate.base in
  if base.agent_policy = None && base.agent_action_policy = None &&
     (not candidate.allow_no_policy || base.agent_require_policy) then
    raise_core "AGENT_POLICY_REQUIRED" "candidate: policy required";
  (match candidate.scope with
   | None ->
       if not candidate.allow_all_tools || base.agent_require_tool_scope then
         raise_core "AGENT_TOOL_SCOPE_REQUIRED" "candidate: tool scope required"
   | Some _ -> ());
  if candidate.allow_all_tools && candidate.scope <> None then
    raise_core "AGENT_INVALID_OPTIONS" "candidate: scope conflicts with all-tools opt-out";
  (match candidate.scope with
   | Some names ->
       List.iter (fun name ->
         if name = "" then
           raise_core "AGENT_INVALID_OPTIONS" "candidate: scope names must be nonempty") names
   | None -> ());
  let scope = match candidate.scope with
    | Some names -> names
    | None -> List.map (fun tool -> tool.tool_name) base.agent_tools
  in
  let effective = {
    base with
    agent_tools = bind_tools scope base.agent_tools;
    agent_allowed_tools = scope;
    agent_tool_selection = base.agent_tool_selection;
    agent_interrupt_on = List.map (fun name -> name) base.agent_interrupt_on;
    agent_call_limit = copy_limit base.agent_call_limit;
    agent_structured_output = copy_structured base.agent_structured_output;
    agent_system_prompt = base.agent_system_prompt;
  } in
  (effective, scope)
