open Praxo_core
module I = Praxo_contract04_delegation_input
module T = Praxo_contract04_delegation_types
module D = Praxo_contract04_delegation
module S = Praxo_spec04_support

let delegation_suite () =
  let fixture = S.delegation_fixture () in
  let traces = ref 0 in
  let steps_count = ref 0 in
  List.iter (fun item ->
    let root = match S.field "root" fixture with Some value -> value | None -> Object [] in
    let root =
      if S.has_key "root" item then
        S.merge_json root (match S.field "root" item with Some value -> value | None -> Object [])
      else root
    in
    let manager = D.create_from_config root in
    let nodes = Hashtbl.create 8 in
    let reservations = Hashtbl.create 8 in
    Hashtbl.add nodes "root" (D.root manager);
    List.iter (fun step ->
      let id = S.opt_string "id" step in
      let reservation_id = S.opt_string "reservation" step in
      let op = S.string_field "op" step in
      let outcome =
        match op with
        | "launch" ->
            let parent_id = S.string_field "parent" step in
            let parent_opt = Hashtbl.find_opt nodes parent_id in
            let result =
              D.admit manager parent_opt (S.string_array_field "tools" step)
                ~identity:(match id with Some value -> value | None -> "")
                ~denied_tools:(S.string_array_field "deniedTools" step)
                ~request:step ()
            in
            begin match result.T.admitted_parent, id with
            | Some node, Some key -> Hashtbl.replace nodes key node
            | _ -> ()
            end;
            result.T.outcome
        | "reserve" ->
            let tool_name = match S.opt_string "tool" step with Some value -> value | None -> "" in
            let node_opt = match id with Some key -> Hashtbl.find_opt nodes key | None -> None in
            let result =
              D.reserve manager node_opt (S.string_field "unit" step)
                (match reservation_id with Some value -> value | None -> "")
                ~tool:tool_name ()
            in
            begin match result.T.reservation_value, reservation_id with
            | Some reservation, Some key -> Hashtbl.replace reservations key reservation
            | _ -> ()
            end;
            result.T.reservation_outcome
        | "dispatch" ->
            let reservation_opt =
              match reservation_id with Some key -> Hashtbl.find_opt reservations key | None -> None
            in
            D.dispatch manager reservation_opt
        | "release" ->
            let reservation_opt =
              match reservation_id with Some key -> Hashtbl.find_opt reservations key | None -> None
            in
            D.release manager reservation_opt
        | "cancel" ->
            let node_opt = match id with Some key -> Hashtbl.find_opt nodes key | None -> None in
            D.cancel manager node_opt
        | "call" ->
            let tool_name = match S.opt_string "tool" step with Some value -> value | None -> "" in
            let node_opt = match id with Some key -> Hashtbl.find_opt nodes key | None -> None in
            D.call manager node_opt (S.string_field "unit" step) ~tool:tool_name ()
        | _ -> failwith ("unknown native trace operation: " ^ op)
      in
      S.check (outcome = S.string_field "expect" step)
        (S.string_field "id" item ^ " step " ^ string_of_int !steps_count ^
         " op=" ^ op ^ " got=" ^ outcome ^ " want=" ^ S.string_field "expect" step);
      incr steps_count
    ) (S.array_field "steps" item);
    let expected = match S.field "expect" item with Some value -> value | None -> Object [] in
    let consumed = D.consumed manager in
    let consumed_value name =
      match List.assoc_opt name consumed with Some value -> value | None -> 0
    in
    let actual = Object [
      ("effects", Number (float_of_int (D.effects manager)));
      ("consumed", Object [
        ("childRuns", Number (float_of_int (consumed_value "childRuns")));
        ("modelCalls", Number (float_of_int (consumed_value "modelCalls")));
        ("toolCalls", Number (float_of_int (consumed_value "toolCalls")));
      ]);
    ] in
    S.check (S.json_equal actual expected)
      (S.string_field "id" item ^ " totals actual=" ^ encode_json actual ^
       " expected=" ^ encode_json expected);
    incr traces
  ) (S.array_field "cases" fixture);
  S.check (!traces = 17) "17 native delegation traces";
  Printf.printf "SPEC04 delegation traces=%d steps=%d passed\n" !traces !steps_count;

  let checks = ref 0 in
  let invalid_limits = [
    parse_json "{}";
    parse_json "{\"childRuns\":1,\"modelCalls\":1}";
    parse_json "{\"childRuns\":true,\"modelCalls\":1,\"toolCalls\":1}";
    parse_json "{\"childRuns\":1.5,\"modelCalls\":1,\"toolCalls\":1}";
    parse_json "{\"childRuns\":-1,\"modelCalls\":1,\"toolCalls\":1}";
    parse_json "{\"childRuns\":2147483648,\"modelCalls\":1,\"toolCalls\":1}";
    parse_json "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1,\"other\":1}";
  ] in
  List.iter (fun limits ->
    let rejected =
      try
        ignore (D.create ~max_depth:(Number 1.0) ~limits
          ~tool_names:[] ~delegable:[] ~ceiling:[] ());
        false
      with
      | Core_error ("AGENT_INVALID_OPTIONS", _) -> true
      | _ -> false
    in
    S.check rejected ("invalid explicit root limits " ^ encode_json limits);
    incr checks
  ) invalid_limits;
  List.iter (fun depth ->
    let rejected =
      try
        ignore (D.create ~max_depth:depth
          ~limits:(parse_json "{\"childRuns\":0,\"modelCalls\":0,\"toolCalls\":0}")
          ~tool_names:[] ~delegable:[] ~ceiling:[] ());
        false
      with
      | Core_error ("AGENT_INVALID_OPTIONS", _) -> true
      | _ -> false
    in
    S.check rejected ("invalid depth " ^ encode_json depth);
    incr checks
  ) [Null; Bool true; Number 0.5; Number (-1.0); Number 2147483648.0];
  let manager = D.create ~max_depth:(Number 1.0)
      ~limits:(parse_json "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1}")
      ~tool_names:["read"] ~delegable:["read"] ~ceiling:["read"] () in
  let first = D.reserve manager (Some (D.root manager)) "modelCalls" "once" () in
  let reservation = match first.T.reservation_value with
    | Some value -> value | None -> failwith "expected reservation" in
  S.check (D.release manager (Some reservation) = "released") "release reservation";
  incr checks;
  S.check ((D.reserve manager (Some (D.root manager)) "modelCalls" "once" ()).T.reservation_outcome =
           "reservation-denied") "released identity cannot be reused";
  incr checks;
  S.check (D.dispatch manager (Some reservation) = "reservation-denied")
    "released handle cannot dispatch";
  incr checks;
  let foreign = D.create ~max_depth:(Number 1.0)
      ~limits:(parse_json "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1}")
      ~tool_names:[] ~delegable:[] ~ceiling:[] () in
  S.check ((D.admit manager (Some (D.root foreign)) [] ()).T.outcome = "parent-denied")
    "foreign parent handle denied";
  incr checks;
  let arguments = parse_json "{\"value\":\"original\"}" in
  let snapshot_policy action =
    let valid =
      match action.action_arguments with
      | Object _ as value ->
          S.opt_string "value" value = Some "original"
      | _ -> false
    in
    decision_make valid (if valid then "" else "denied")
  in
  let snapshots = D.create ~max_depth:(Number 1.0)
      ~limits:(parse_json "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1}")
      ~tool_names:["read"] ~delegable:["read"] ~ceiling:["read"]
      ~policies:[snapshot_policy] () in
  let action = agent_action_make "tool.invoke" "snapshot" "read" arguments in
  let reserved = D.reserve snapshots (Some (D.root snapshots)) "toolCalls" "snapshot"
      ~tool:"read" ~action () in
  ignore (S.merge_json arguments (Object [("value", String "changed")]));
  let reserved_reservation = match reserved.T.reservation_value with
    | Some value -> value | None -> failwith "expected snapshot reservation" in
  S.check (reserved.T.reservation_outcome = "reserved" &&
           D.dispatch snapshots (Some reserved_reservation) = "dispatched")
    "reservation owns private argument snapshot";
  incr checks;
  Printf.printf "SPEC04 delegation root/reservation edges=%d passed\n" !checks
