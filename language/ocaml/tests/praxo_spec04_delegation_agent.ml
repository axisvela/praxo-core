open Praxo_core
module T = Praxo_contract04_delegation_types
module D = Praxo_contract04_delegation
module DA = Praxo_contract04_delegation_agent
module S = Praxo_spec04_support

let callback_model callback =
  let calls = ref 0 in
  let model = {
    generate = (fun request -> incr calls; callback request);
    generate_stream = None;
  } in
  (model, calls)

let manager04 tools ?(children = 2) ?(models = 4) ?(tool_calls = 2)
    ?(policies = []) ?(denied = []) ?(policy_error = false) ?(workers = 1)
    ?(queue_capacity = 64) () =
  let limits = Object [
    ("childRuns", Number (float_of_int children));
    ("modelCalls", Number (float_of_int models));
    ("toolCalls", Number (float_of_int tool_calls));
  ] in
  D.create ~max_depth:(Number 2.0) ~limits
    ~tool_names:["read"; "write"] ~delegable:["read"]
    ~ceiling:["read"; "write"] ~tools ~policies ~denied_tools:denied
    ~policy_error ~workers ~queue_capacity ()

let consumed_value manager unit =
  match List.assoc_opt unit (D.consumed manager) with Some value -> value | None -> 0

let check_consumed manager children models tool_calls label =
  S.check (consumed_value manager "childRuns" = children &&
           consumed_value manager "modelCalls" = models &&
           consumed_value manager "toolCalls" = tool_calls)
    (label ^ ": " ^ encode_json (Object [
      ("childRuns", Number (float_of_int (consumed_value manager "childRuns")));
      ("modelCalls", Number (float_of_int (consumed_value manager "modelCalls")));
      ("toolCalls", Number (float_of_int (consumed_value manager "toolCalls")));
    ]))

let run_wait manager task =
  DA.wait manager task

let delegation_agent_suite () =
  let tests = ref 0 in
  let effects = S.make_effects () in
  let make_tools () = [
    tool_make "read" "read" (fun _ ->
      S.effects_inc_threadsafe effects; String "read");
    tool_make "write" "write" (fun _ ->
      S.effects_inc_threadsafe effects; String "write");
  ] in
  let registry = make_tools () in

  let good = manager04 registry () in
  let model1, _calls1, _, _ = S.one_tool_model "read" in
  let task = DA.launch_agent good (Some (D.root good)) ["read"] model1
      (session_make "child" []) "go" in
  let first_result = run_wait good task in
  S.check (first_result.T.task_result_state = "completed" && S.effects_snapshot effects = 1)
    ("real Agent child succeeds: " ^ first_result.T.task_result_state);
  check_consumed good 1 2 1 "actual model/tool budget";
  let child_node = T.task_parent task in
  S.check (T.depth child_node = 1) "task exposes parent node";
  let model2, _calls2, _, _ = S.one_tool_model "read" in
  let descendant = DA.launch_agent good (Some child_node) ["read"] model2
      (session_make "descendant" []) "go" in
  let descendant_result = run_wait good descendant in
  S.check (descendant_result.T.task_result_state = "completed" &&
           S.effects_snapshot effects = 2)
    ("real descendant shares budget: " ^ descendant_result.T.task_result_state);
  check_consumed good 2 4 2 "root ledger shared";
  let untouched_model, untouched_calls, _, _ = S.one_tool_model "read" in
  let denied_launch =
    try
      ignore (DA.launch_agent good (Some (D.root good)) ["read"] untouched_model
        (session_make "overflow" []) "go");
      false
    with error -> S.error_code_of_exn error = "AGENT_INVALID_OPTIONS"
  in
  S.check (denied_launch && !untouched_calls = 0 && S.effects_snapshot effects = 2)
    "exhausted admission has no effects";
  incr tests;

  let budgets = manager04 registry ~children:2 ~models:2 ~tool_calls:1 () in
  let a_model, _, _, _ = S.one_tool_model "read" in
  let a = DA.launch_agent budgets (Some (D.root budgets)) ["read"] a_model
      (session_make "a" []) "go" in
  S.check ((run_wait budgets a).T.task_result_state = "completed") "first sibling completes";
  let second_model, second_calls, _, _ = S.one_tool_model "read" in
  let b = DA.launch_agent budgets (Some (D.root budgets)) ["read"] second_model
      (session_make "b" []) "go" in
  let blocked = run_wait budgets b in
  S.check (blocked.T.task_result_state = "failed" &&
           (match blocked.T.task_result_error with
            | Some error -> S.error_code_of_exn error = "AGENT_MODEL_CALL_LIMIT"
            | None -> false) && !second_calls = 0)
    "shared actual model limit";
  incr tests;

  let tool_budget = manager04 registry ~children:2 ~models:4 ~tool_calls:1 () in
  let first_tool_model, _, _, _ = S.one_tool_model "read" in
  let first_tool = DA.launch_agent tool_budget (Some (D.root tool_budget)) ["read"]
      first_tool_model (session_make "t1" []) "go" in
  ignore (run_wait tool_budget first_tool);
  let before_effects = S.effects_snapshot effects in
  let second_tool_model, _, _, _ = S.one_tool_model "read" in
  let second_tool = DA.launch_agent tool_budget (Some (D.root tool_budget)) ["read"]
      second_tool_model (session_make "t2" []) "go" in
  let tool_blocked = run_wait tool_budget second_tool in
  S.check (tool_blocked.T.task_result_state = "failed" &&
           (match tool_blocked.T.task_result_error with
            | Some error -> S.error_code_of_exn error = "AGENT_TOOL_CALL_LIMIT"
            | None -> false) && S.effects_snapshot effects = before_effects)
    "tool limit before actual invocation";
  incr tests;

  List.iter (fun error_backend ->
    let inherited action =
      if action.action_kind = "tool.invoke" then begin
        if error_backend then failwith "backend failed";
        decision_make false "parent denied"
      end else decision_make true ""
    in
    let denied = manager04 registry ~policies:[inherited] () in
    let current_effects = S.effects_snapshot effects in
    let child_model, _, _, _ = S.one_tool_model "read" in
    let child = DA.launch_agent denied (Some (D.root denied)) ["read"]
        child_model (session_make "deny" []) "go" ~policy:S.allow_policy in
    let result = run_wait denied child in
    let expected_code = if error_backend then "POLICY_ERROR" else "AGENT_POLICY_DENIED" in
    S.check (result.T.task_result_state = "failed" &&
             (match result.T.task_result_error with
              | Some error -> S.error_code_of_exn error = expected_code
              | None -> false) && S.effects_snapshot effects = current_effects)
      ("inherited policy cannot be replaced: expected " ^ expected_code);
    incr tests
  ) [false; true];

  let narrowed = manager04 registry () in
  let narrow_model, _, _, _ = S.one_tool_model "read" in
  let narrow = DA.launch_agent narrowed (Some (D.root narrowed)) ["read"]
      narrow_model (session_make "narrow" []) "go" ~policy:S.deny_tools_policy in
  S.check ((run_wait narrowed narrow).T.task_result_state = "failed") "child policy narrows";
  let empty_model, _, _, _ = S.script_model [Object [("content", String "empty")]] in
  let empty = DA.launch_agent narrowed (Some (D.root narrowed)) [] empty_model
      (session_make "empty" []) "go" in
  let empty_result = run_wait narrowed empty in
  S.check (match empty_result.T.task_result_value with
           | Some value -> value.result_output = "empty"
           | None -> false) "empty tool scope is valid";
  S.check ((D.admit narrowed (Some (D.root narrowed)) ["write"] ()).T.outcome = "scope-denied")
    "widening rejected before budget";
  incr tests;

  let frozen = manager04 registry () in
  let replacement = S.make_effects () in
  let replacement_tool = tool_make "read" "replaced" (fun _ ->
    S.effects_inc_threadsafe replacement; String "replaced") in
  let new_tool = tool_make "new" "new" (fun _ ->
    S.effects_inc_threadsafe replacement; String "new") in
  ignore (replacement_tool, new_tool);
  let frozen_model, _, _, _ = S.one_tool_model "read" in
  let frozen_task = DA.launch_agent frozen (Some (D.root frozen)) ["read"]
      frozen_model (session_make "frozen" []) "go" in
  S.check ((run_wait frozen frozen_task).T.task_result_state = "completed" &&
           S.effects_snapshot replacement = 0) "tool identity frozen";
  S.check ((D.admit frozen (Some (D.root frozen)) ["new"] ()).T.outcome = "scope-denied")
    "registry cannot widen";
  incr tests;

  let failed = manager04 registry ~children:2 ~models:1 ~tool_calls:0 () in
  let entered = ref 0 in
  let bad_model, _bad_calls = callback_model (fun _ ->
    incr entered;
    failwith "model failed") in
  let bad = DA.launch_agent failed (Some (D.root failed)) [] bad_model
      (session_make "bad" []) "go" in
  S.check ((run_wait failed bad).T.task_result_state = "failed") "child failure observed";
  let sibling_model, _sibling_calls = callback_model (fun _ ->
    incr entered;
    S.static_response "no") in
  let sibling = DA.launch_agent failed (Some (D.root failed)) [] sibling_model
      (session_make "sibling" []) "go" in
  let sibling_result = run_wait failed sibling in
  S.check (sibling_result.T.task_result_state = "failed" && !entered = 1 &&
           consumed_value failed "modelCalls" = 1)
    "failed dispatch never refunds sibling budget";
  incr tests;

  let text_policy action =
    let allowed =
      action.action_kind <> "tool.invoke" ||
      (match action.action_arguments with
       | Object _ as arguments -> S.opt_string "text" arguments = Some "hello"
       | _ -> false)
    in
    decision_make allowed (if allowed then "" else "denied")
  in
  let edited = manager04 registry ~policies:[text_policy] () in
  let edit_decision _ = interrupt_decision_make
      ~arguments:(parse_json "{\"text\":\"changed\"}") interrupt_edit in
  let edit_model, _, _, _ = S.one_tool_model "read" in
  let edit_task = DA.launch_agent edited (Some (D.root edited)) ["read"]
      edit_model (session_make "edit" []) "go"
      ~on_interrupt_decision:edit_decision ~interrupt_on:["read"] in
  let edit_result = run_wait edited edit_task in
  S.check (edit_result.T.task_result_state = "failed" &&
           (match edit_result.T.task_result_error with
            | Some error -> S.error_code_of_exn error = "AGENT_POLICY_DENIED"
            | None -> false) && consumed_value edited "toolCalls" = 0)
    "final child HITL edit reauthorized";
  incr tests;

  let canceled = manager04 registry () in
  DA.pause canceled;
  let queued_model, queued_calls, _, _ = S.one_tool_model "read" in
  let queued = DA.launch_agent canceled (Some (D.root canceled)) ["read"]
      queued_model (session_make "queued" []) "go" in
  ignore (D.cancel canceled (Some (D.root canceled)));
  DA.resume canceled;
  let queued_result = run_wait canceled queued in
  S.check (queued_result.T.task_result_state = "cancelled" && !queued_calls = 0 &&
           consumed_value canceled "childRuns" = 1)
    "queued cancel has zero runner entries";
  incr tests;

  let running = manager04 registry () in
  let running_model, _running_calls = callback_model (fun _ ->
    ignore (D.cancel running (Some (D.root running)));
    S.static_response "remote completed") in
  let running_task = DA.launch_agent running (Some (D.root running)) []
      running_model (session_make "running" []) "go" in
  let running_result = run_wait running running_task in
  S.check (running_result.T.task_result_state = "cancelled" &&
           consumed_value running "modelCalls" = 1 &&
           running_result.T.task_result_value = None &&
           running_result.T.task_result_error = None)
    ("running cancellation keeps dispatch debit: " ^ running_result.T.task_result_state);
  S.check ((run_wait running running_task).T.task_result_state = "cancelled")
    "single terminal result";
  incr tests;

  let queued_capacity = manager04 registry ~children:4 ~queue_capacity:1 () in
  DA.pause queued_capacity;
  let cap_model1, _ = callback_model (fun _ -> S.static_response "one") in
  let cap_model2, _ = callback_model (fun _ -> S.static_response "two") in
  let cap_model3, _ = callback_model (fun _ -> S.static_response "three") in
  let cap1 = DA.launch_agent queued_capacity (Some (D.root queued_capacity)) []
      cap_model1 (session_make "cap1" []) "go" in
  let cap2 = DA.launch_agent queued_capacity (Some (D.root queued_capacity)) []
      cap_model2 (session_make "cap2" []) "go" in
  ignore (D.cancel queued_capacity (Some (T.task_parent cap1)));
  let cap1_result = run_wait queued_capacity cap1 in
  let cap3 = DA.launch_agent queued_capacity (Some (D.root queued_capacity)) []
      cap_model3 (session_make "cap3" []) "go" in
  DA.resume queued_capacity;
  let cap2_result = run_wait queued_capacity cap2 in
  let cap3_result = run_wait queued_capacity cap3 in
  S.check (cap1_result.T.task_result_state = "cancelled" &&
           cap2_result.T.task_result_state = "completed" &&
           cap3_result.T.task_result_state = "completed" &&
           consumed_value queued_capacity "childRuns" = 3)
    "queued cancel releases queue capacity without refunding childRuns";
  incr tests;

  let terminal = manager04 registry () in
  let terminal_model, _ = callback_model (fun _ -> S.static_response "kept") in
  let terminal_task = DA.launch_agent terminal (Some (D.root terminal)) []
      terminal_model (session_make "terminal" []) "go" in
  let terminal_result = run_wait terminal terminal_task in
  ignore (D.cancel terminal (Some (T.task_parent terminal_task)));
  let terminal_again = run_wait terminal terminal_task in
  S.check (terminal_result.T.task_result_state = "completed" &&
           terminal_again.T.task_result_state = "completed" &&
           (match terminal_again.T.task_result_value with
            | Some value -> value.result_output = "kept"
            | None -> false))
    "completed terminal snapshot is preserved after cancel";
  incr tests;

  let concurrent = manager04 registry ~children:4 ~models:4 ~tool_calls:0 ~workers:4 () in
  let entered_counter = S.make_effects () in
  let accepted = ref [] in
  let refused = ref 0 in
  for index = 0 to 23 do
    let model, _calls = callback_model (fun _ ->
      S.effects_inc_threadsafe entered_counter;
      S.static_response "ok") in
    try
      let accepted_task = DA.launch_agent concurrent (Some (D.root concurrent)) []
          model (session_make ("parallel-" ^ string_of_int index) []) "go" in
      accepted := !accepted @ [accepted_task]
    with error ->
      S.check (S.error_code_of_exn error = "AGENT_INVALID_OPTIONS")
        "concurrent refusal code";
      incr refused
  done;
  List.iter (fun accepted_task ->
    S.check ((run_wait concurrent accepted_task).T.task_result_state = "completed")
      "concurrent task completed") !accepted;
  S.check (List.length !accepted = 4 && !refused = 20 &&
           S.effects_snapshot entered_counter = 4)
    ("atomic concurrent admission exact capacity: accepted=" ^
     string_of_int (List.length !accepted) ^ " refused=" ^ string_of_int !refused);
  check_consumed concurrent 4 4 0 "no concurrent oversubscription";
  incr tests;

  Printf.printf "SPEC04 real Agent tests=%d concurrency=4 admitted=4 denied=20 passed\n" !tests
