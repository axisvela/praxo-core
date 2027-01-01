open Praxo_types

let check condition message = if not condition then failwith ("lifecycle: " ^ message)

let contains text needle =
  let length = String.length needle in
  let rec loop index =
    if index + length > String.length text then false
    else if String.sub text index length = needle then true
    else loop (index + 1)
  in
  loop 0

let ends events name =
  List.filter (fun (event : Praxo_observation.event) ->
    event.phase = "end" && event.name = name) events

let starts events name =
  List.filter (fun (event : Praxo_observation.event) ->
    event.phase = "start" && event.name = name) events

let parent_named starts events child_name parent_name =
  List.exists (fun (child : Praxo_observation.event) ->
    child.name = child_name && child.parent_id <> "" &&
    List.exists (fun (parent : Praxo_observation.event) ->
      parent.name = parent_name && parent.id = child.parent_id) starts) starts

let run_lifecycle_test () =
  let events = ref [] in
  let calls = ref 0 in
  let tool_calls = ref 0 in
  let model = {
    generate = (fun request ->
      let step = !calls in
      incr calls;
      if step = 0 then
        Praxo_message.response_make
          (Praxo_message.assistant_message "" [
            Praxo_message.tool_invocation_make "c1" "echo"
              (Object [("text", String "argument-private")])])
          (Praxo_message.usage_make 0 0)
      else
        Praxo_message.response_make (Praxo_message.assistant_message "private-output" [])
          (Praxo_message.usage_make 0 0));
    generate_stream = None;
  } in
  let tool = Praxo_agent.tool_make "echo" "Echo" (fun arguments ->
    incr tool_calls;
    arguments) in
  let options = { (Praxo_agent.agent_options model) with
    agent_tools = [tool];
    agent_allowed_tools = ["echo"];
    agent_policy = Some (fun _ -> true); } in
  let result =
    Praxo_observation.with_observer (fun event -> events := !events @ [event])
      (fun () ->
        Praxo_agent.run_agent options (Praxo_runtime.session_make "session-private" []) "private-prompt")
  in
  check (result.result_output = "private-output" && !tool_calls = 1) "agent result";
  let all = !events in
  let starts_list = List.filter (fun (event : Praxo_observation.event) -> event.phase = "start") all in
  let ends_list = List.filter (fun (event : Praxo_observation.event) -> event.phase = "end") all in
  check (List.length starts_list = List.length ends_list && starts_list <> []) "balanced";
  List.iter (fun name ->
    check (ends all name <> []) ("end " ^ name);
    check (List.exists (fun (event : Praxo_observation.event) ->
      event.name = name && event.outcome = "completed") all) ("completed " ^ name))
    ["agent.run"; "policy.evaluate"; "model.generate"; "model.attempt";
     "tool.invoke"; "tool.attempt"];
  check (parent_named starts_list all "model.generate" "agent.run") "model parent";
  check (parent_named starts_list all "model.attempt" "model.generate") "attempt parent";
  check (parent_named starts_list all "tool.invoke" "agent.run") "tool parent";
  check (parent_named starts_list all "tool.attempt" "tool.invoke") "tool attempt parent";
  check (parent_named starts_list all "policy.evaluate" "model.generate" ||
         parent_named starts_list all "policy.evaluate" "tool.invoke") "policy parent";
  check (List.exists (fun (event : Praxo_observation.event) ->
    event.name = "model.attempt" && event.action_id <> "" && event.attempt_id <> "") all)
    "action and attempt identity";

  let isolated = Praxo_middleware.static_model "ok" in
  let isolated_options = { (Praxo_agent.agent_options isolated) with
    agent_events = None } in
  let isolated_result =
    Praxo_observation.with_observer (fun (_ : Praxo_observation.event) -> failwith "observer")
      (fun () -> Praxo_agent.run_agent isolated_options (Praxo_runtime.session_make "s" []) "p")
  in
  check (isolated_result.result_output = "ok") "observer failure isolation";

  events := [];
  let denied_options = { (Praxo_agent.agent_options (Praxo_middleware.static_model "unused")) with
    agent_policy = Some (fun _ -> false) } in
  let denied_code = ref "" in
  (try
     ignore (Praxo_observation.with_observer (fun event -> events := !events @ [event])
       (fun () -> Praxo_agent.run_agent denied_options (Praxo_runtime.session_make "s" []) "p"))
   with error -> denied_code := error_code error);
  check (!denied_code = "AGENT_POLICY_DENIED") "policy denial code";
  check (List.exists (fun (event : Praxo_observation.event) ->
    event.name = "policy.evaluate" && event.phase = "end" && event.outcome = "policy-denied")
    !events) "policy denial outcome";
  check (ends !events "model.attempt" = []) "denied model has no attempt";

  events := [];
  let attempts = ref 0 in
  ignore (Praxo_observation.with_observer (fun event -> events := !events @ [event])
    (fun () ->
      Praxo_observation.protect "model.generate" (fun () ->
        Praxo_observation.provider_retry ~max_attempts:2 ~retry:(fun _ -> true)
          (fun () ->
            let attempt = !attempts in
            incr attempts;
            if attempt = 0 then raise (Core_error ("PROVIDER_HTTP", "private"))
            else Praxo_message.response_make
              (Praxo_message.assistant_message "retried" []) (Praxo_message.usage_make 0 0)))));
  check (List.length (ends !events "model.generate") = 1) "one logical model action";
  check (List.length (ends !events "model.attempt") = 2) "two provider attempts";
  let attempt_ends = ends !events "model.attempt" in
  check (List.for_all (fun (event : Praxo_observation.event) ->
    event.action_id = (List.hd (ends !events "model.generate")).action_id) attempt_ends)
    "attempts share action";
  check ((List.nth attempt_ends 0).attempt_id <> (List.nth attempt_ends 1).attempt_id)
    "distinct attempt ids";

  let requests = ref [] in
  let transport path body =
    requests := !requests @ [(path, Praxo_json.encode_json body)]
  in
  let adapter =
    Praxo_otlp.create ~include_ids:true
      ~traceparent:"00-12345678901234567890123456789012-1234567890123456-00"
      ~tracestate:"vendor=value"
      ~links:["00-abcdefabcdefabcdefabcdefabcdefab-abcdefabcdefabcd-01"]
      ~transport () in
  let exported = ref 0 in
  let calls = ref 0 in
  let observed_model = {
    generate = (fun _ ->
      let step = !calls in
      incr calls;
      if step = 0 then
        Praxo_message.response_make
          (Praxo_message.assistant_message "" [
            Praxo_message.tool_invocation_make "c1" "echo"
              (Object [("text", String "argument-private")])])
          (Praxo_message.usage_make 0 0)
      else
        Praxo_message.response_make (Praxo_message.assistant_message "private-output" [])
          (Praxo_message.usage_make 0 0));
    generate_stream = None;
  } in
  ignore (Praxo_observation.with_observer (Praxo_otlp.observe adapter)
    (fun () ->
      Praxo_agent.run_agent
        { (Praxo_agent.agent_options observed_model) with
          agent_tools = [tool];
          agent_allowed_tools = ["echo"];
          agent_policy = Some (fun _ -> true) }
        (Praxo_runtime.session_make "session-1" []) "private-prompt"));
  check (Praxo_otlp.pending adapter > 0 && !requests = []) "nonblocking export queue";
  exported := Praxo_otlp.flush adapter;
  check (!exported > 0 && !requests <> []) "explicit flush";
  let joined = String.concat "\n" (List.map snd !requests) in
  check (contains joined "agent.run") "span name exported";
  List.iter (fun needle ->
    check (contains joined needle) ("exported " ^ needle))
    ["praxo.run.id"; "12345678901234567890123456789012"; "abcdefabcdefabcd";
     "praxo.execution.runs"];
  List.iter (fun forbidden ->
    check (not (contains joined forbidden)) ("privacy " ^ forbidden))
    ["private-prompt"; "private-output"; "argument-private"];
  check (Praxo_otlp.pending adapter = 0) "flushed queue empty";

  let bounded = Praxo_otlp.create ~capacity:1 ~transport:(fun _ _ -> ()) () in
  let bounded_model = { (Praxo_agent.agent_options (Praxo_middleware.static_model "ok")) with
    agent_policy = Some (fun _ -> true) } in
  ignore (Praxo_observation.with_observer (Praxo_otlp.observe bounded)
    (fun () -> Praxo_agent.run_agent bounded_model (Praxo_runtime.session_make "s" []) "p"));
  check (Praxo_otlp.pending bounded <= 1 && Praxo_otlp.dropped bounded >= 1) "bounded queue";

  let failing = Praxo_otlp.create
    ~transport:(fun _ _ -> failwith "private-transport") () in
  ignore (Praxo_observation.with_observer (Praxo_otlp.observe failing)
    (fun () -> Praxo_agent.run_agent bounded_model (Praxo_runtime.session_make "s" []) "p"));
  let before = Praxo_otlp.pending failing in
  check (before > 0 && Praxo_otlp.flush failing = 0 && Praxo_otlp.pending failing = before)
    "failed flush retains pending";

  let rejected = ref false in
  (try ignore (Praxo_otlp.create
     ~traceparent:"00-00000000000000000000000000000000-1234567890123456-01"
     ~transport:(fun _ _ -> ()) ())
   with _ -> rejected := true);
  check !rejected "invalid traceparent rejected";
  print_endline "OCaml lifecycle OTLP tests passed"

let () = run_lifecycle_test ()
