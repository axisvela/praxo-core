open Praxo_core
module I = Praxo_contract04_delegation_input
module T = Praxo_contract04_delegation_types
module D = Praxo_contract04_delegation

let rec pump_locked manager =
  if not manager.T.paused && manager.T.active < manager.T.workers then begin
    let rec next_task () =
      match manager.T.queue with
      | [] -> None
      | task :: rest ->
          manager.T.queue <- rest;
          if task.T.task_state <> "queued" then next_task ()
          else if task.T.task_node.T.cancelled then begin
            task.T.task_state <- "cancelled";
            task.T.task_done <- true;
            next_task ()
          end else Some task
    in
    match next_task () with
    | None -> ()
    | Some task ->
        task.T.task_state <- "running";
        manager.T.active <- manager.T.active + 1;
        let result, error =
          try (Some (task.T.task_run ()), None)
          with failure -> (None, Some failure)
        in
        if task.T.task_node.T.cancelled then begin
          task.T.task_result <- None;
          task.T.task_error <- None;
          task.T.task_state <- "cancelled"
        end else begin
          task.T.task_result <- result;
          task.T.task_error <- error;
          task.T.task_state <-
            if error <> None then "failed" else "completed"
        end;
        task.T.task_done <- true;
        if manager.T.active > 0 then manager.T.active <- manager.T.active - 1;
        pump_locked manager
  end

let run_agent manager parent model session prompt on_interrupt_decision interrupt_on =
  if not (T.has_node manager parent) then
    I.reject_delegation "parent-denied" "childRuns";
  let session_id = session.session_id in
  let budget_model = {
    generate = (fun request ->
      let outcome = D.call manager (Some parent) "modelCalls" () in
      if outcome <> "dispatched" then I.reject_delegation outcome "modelCalls";
      model.generate request);
    generate_stream = None;
  } in
  let wrapped_tools =
    List.filter_map (fun name ->
      match T.frozen_tool manager name with
      | None -> None
      | Some inner ->
          Some {
            inner with
            tool_invoke = (fun arguments ->
              let snapshot = I.copy_json arguments in
              let action =
                agent_action_make "tool.invoke" session_id inner.tool_name snapshot in
              let outcome =
                D.call manager (Some parent) "toolCalls"
                  ~tool:inner.tool_name ~action ()
              in
              if outcome <> "dispatched" then
                I.reject_delegation outcome "toolCalls";
              inner.tool_invoke snapshot);
          }
    ) parent.T.tool_names
  in
  let policy_hook action =
    let unit =
      if action.action_kind = "tool.invoke" then "toolCalls" else "modelCalls"
    in
    let result =
      D.authorize_code manager (Some parent) unit
        ~tool:action.action_tool_name ~action ()
    in
    if result = "allowed" || result = "cancelled" then
      decision_make true ""
    else
      I.reject_delegation result unit
  in
  let base = {
    (agent_options budget_model) with
    agent_tools = wrapped_tools;
    agent_allowed_tools = parent.T.tool_names;
    agent_action_policy = Some policy_hook;
    agent_require_policy = true;
    agent_require_tool_scope = false;
    agent_interrupt_on = interrupt_on;
    agent_on_interrupt_decision = on_interrupt_decision;
    agent_max_steps = 8;
  } in
  let options = {
    (Praxo_candidate.options budget_model) with
    base;
    scope = Some parent.T.tool_names;
    allow_no_policy = false;
    allow_all_tools = false;
    cancellation = Some (fun () -> parent.T.cancelled);
  } in
  Praxo_candidate.run options session prompt

let launch_agent ?policy ?(request = Object []) ?on_interrupt_decision
    ?(interrupt_on = []) manager parent_opt tools model session prompt =
  D.with_lock manager (fun () ->
    let queued_count =
      List.fold_left (fun count task ->
        if task.T.task_state = "queued" then count + 1 else count)
        0 manager.T.queue
    in
    if queued_count + manager.T.active >=
       manager.T.queue_capacity + manager.T.workers then
      I.reject_delegation "queue-denied" "childRuns";
    let admission =
      D.admit_locked manager parent_opt tools "" [] policy request
    in
    match admission.T.admitted_parent with
    | None -> I.reject_delegation admission.T.outcome "childRuns"
    | Some node ->
        let run_fn () =
          run_agent manager node model session prompt on_interrupt_decision interrupt_on
        in
        let task = {
          T.task_node = node;
          task_state = "queued";
          task_done = false;
          task_result = None;
          task_error = None;
          task_run = run_fn;
        } in
        manager.T.tasks <- manager.T.tasks @ [task];
        manager.T.queue <- manager.T.queue @ [task];
        pump_locked manager;
        task)

let pause manager =
  D.with_lock manager (fun () -> manager.T.paused <- true)

let resume manager =
  D.with_lock manager (fun () ->
    manager.T.paused <- false;
    pump_locked manager)

let wait ?(timeout_ms = 10000) manager task =
  ignore manager;
  let deadline = Unix.gettimeofday () +. float_of_int timeout_ms /. 1000.0 in
  let rec loop () =
    let finished = task.T.task_done in
    let snapshot = {
      T.task_result_state = task.T.task_state;
      task_result_value = task.T.task_result;
      task_result_error = task.T.task_error;
    } in
    if finished then snapshot
    else if Unix.gettimeofday () >= deadline then
      raise (Failure "contract04 delegation task wait timed out")
    else begin
      Unix.sleepf 0.001;
      loop ()
    end
  in
  loop ()
