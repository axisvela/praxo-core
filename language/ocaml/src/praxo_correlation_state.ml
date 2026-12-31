open Praxo_types
open Praxo_correlation_types

let host_ref_fields = [
  ("scopeRef", ["scope"]);
  ("correlationRef", ["correlation"]);
  ("sessionRef", ["session"]);
  ("processRef", ["process"])
]

let start_run parent run_id session_id host =
  let run_id_text = valid_id_json run_id in
  let host_fields = match host with
    | None -> []
    | Some (Object fields) -> fields
    | Some _ -> raise_invalid "host context must be an object" in
  List.iter (fun (key, _) ->
    if not (List.mem_assoc key host_ref_fields) then
      raise_invalid "host context contains non-host keys") host_fields;
  let host_refs = List.filter_map (fun (key, allowed) ->
    match lookup_field key (Object host_fields) with
    | None -> None
    | Some raw -> Some (key, validate_ref raw (Some allowed) false)) host_ref_fields in
  let base_fields = match parent with
    | None ->
        let fields = [("runId", String run_id_text); ("rootRunId", String run_id_text)] in
        (match session_id with
         | None -> fields
         | Some item -> put_field "sessionId" item fields)
    | Some parent_value ->
        let p = validate_snapshot parent_value in
        let parent_run_id = require_string_field "runId" p "parent run has no runId" in
        if parent_run_id = run_id_text then
          raise_invalid "spawn runId must differ from parent runId";
        let root = match string_field "rootRunId" p with
          | Some text when String.length text > 0 -> text
          | _ -> parent_run_id in
        let fields = [("runId", String run_id_text); ("rootRunId", String root);
                      ("parentRunId", String parent_run_id)] in
        let fields = List.fold_left (fun acc key ->
          match lookup_field key p with
          | Some item -> put_field key item acc
          | None -> acc) fields
          ["scopeRef"; "sessionRef"; "correlationRef"; "processRef"] in
        (match session_id with
         | Some item -> put_field "sessionId" item fields
         | None ->
             match lookup_field "sessionId" p with
             | Some item -> put_field "sessionId" item fields
             | None -> fields) in
  let with_host = List.fold_left (fun acc (key, item) -> put_field key item acc)
    base_fields host_refs in
  validate_snapshot (Object with_host)

let start_action snapshot action_id =
  let validated = validate_snapshot snapshot in
  let action_text = valid_id_json action_id in
  let fields = remove_field "attemptId" (fields_of validated) in
  validate_snapshot (Object (put_field "actionId" (String action_text) fields))

let start_attempt snapshot attempt_id =
  let validated = validate_snapshot snapshot in
  (match string_field "actionId" validated with
   | Some _ -> ()
   | None -> raise_invalid "attempt requires actionId");
  let attempt_text = valid_id_json attempt_id in
  (match string_field "attemptId" validated with
   | Some current when current = attempt_text ->
       raise_invalid "attemptId must be fresh per dispatch"
   | _ -> ());
  let fields = put_field "attemptId" (String attempt_text) (fields_of validated) in
  validate_snapshot (Object fields)

let authorize_retry value =
  if not (is_object value) then raise_invalid "retry input must be an object";
  let certainty = match lookup_field "effectCertainty" value with
    | Some (String text) when List.mem text effect_certainties -> text
    | _ -> raise_invalid "unknown effectCertainty" in
  List.iter (fun key ->
    match lookup_field key value with
    | None -> ()
    | Some (Bool _) -> ()
    | Some _ -> raise_invalid (key ^ " must be boolean"))
    ["idempotent"; "hasIdempotencyKey"; "reconciled"; "effectConfirmedAbsent"];
  let flag key = match lookup_field key value with Some (Bool true) -> true | _ -> false in
  let idempotent = flag "idempotent" in
  let has_key = flag "hasIdempotencyKey" in
  let reconciled = flag "reconciled" in
  let absent = flag "effectConfirmedAbsent" in
  let allowed, reason =
    if certainty = "committed" then (false, "committed-effect")
    else if certainty = "not-started" || certainty = "proven-no-effect" then
      (true, "no-effect-evidence")
    else if reconciled && absent then (true, "reconciled-absent")
    else if idempotent && has_key then (true, "idempotency-key")
    else (false, "unknown-effect-no-idempotency") in
  Object [("allowRetry", Bool allowed); ("reason", String reason)]

let resume_run previous new_run_id checkpoint_ref relation host_scope_ref =
  let p = validate_snapshot previous in
  let previous_run_id = require_string_field "runId" p "previous run has no runId" in
  let new_run_id_text = valid_id_json new_run_id in
  if new_run_id_text = previous_run_id then raise_invalid "resume must mint a new runId";
  let relation_text = match relation with
    | String text when text = "resume-of" || text = "retry-of" -> text
    | _ -> raise_invalid "resume relation must be resume-of or retry-of" in
  let run_target = Object [
    ("source", String "praxo-core"); ("type", String "run");
    ("id", String previous_run_id); ("verified", Bool true)] in
  let first_link = Object [("type", String relation_text); ("target", run_target)] in
  let fields = ref [("runId", String new_run_id_text); ("rootRunId", String new_run_id_text)] in
  let links = ref [first_link] in
  (match checkpoint_ref with
   | None -> ()
   | Some raw ->
       let cref = validate_ref raw (Some ["checkpoint"]) false in
       fields := put_field "checkpointRef" cref !fields;
       links := !links @ [Object [("type", String relation_text); ("target", cref)]]);
  List.iter (fun key ->
    match lookup_field key p with
    | Some item -> fields := put_field key item !fields
    | None -> ()) ["sessionId"; "correlationRef"; "processRef"];
  (match host_scope_ref with
   | None -> ()
   | Some raw ->
       let scope = validate_ref raw (Some ["scope"]) false in
       fields := put_field "scopeRef" scope !fields);
  fields := put_field "causalLinks" (Array !links) !fields;
  validate_snapshot (Object !fields)

let add_causal_link snapshot link_value untrusted =
  let validated = validate_snapshot snapshot in
  let item = validate_link link_value untrusted in
  let links = match lookup_field "causalLinks" validated with
    | Some (Array items) -> items
    | _ -> [] in
  if List.exists (fun existing -> link_key existing = link_key item) links then
    validate_snapshot validated
  else begin
    if List.length links >= 16 then raise_invalid "causalLinks limit reached";
    let fields = put_field "causalLinks" (Array (links @ [item])) (fields_of validated) in
    validate_snapshot (Object fields)
  end

let ref_verified value = match lookup_field "verified" value with Some (Bool flag) -> flag | _ -> false
let set_verified flag value = Object (put_field "verified" (Bool flag) (fields_of value))

let add_domain_ref snapshot ref_value untrusted =
  let validated = validate_snapshot snapshot in
  let item = validate_ref ref_value None untrusted in
  let refs = match lookup_field "domainRefs" validated with
    | Some (Array items) -> items
    | _ -> [] in
  let key = ref_key item in
  let found = ref false in
  let updated_refs = List.map (fun existing ->
    if ref_key existing = key then begin
      found := true;
      set_verified (ref_verified existing && ref_verified item) existing
    end else existing) refs in
  if !found then
    validate_snapshot (Object (put_field "domainRefs" (Array updated_refs) (fields_of validated)))
  else begin
    if List.length refs >= 32 then raise_invalid "domainRefs limit reached";
    let fields = put_field "domainRefs" (Array (refs @ [item])) (fields_of validated) in
    validate_snapshot (Object fields)
  end

let merge_ref_pair a b = set_verified (ref_verified a && ref_verified b) b

let merge_domain_refs a_items e_items =
  let entries = ref [] in
  let order = ref [] in
  let add_or_merge value merge =
    let key = ref_key value in
    match List.assoc_opt key !entries with
    | Some existing ->
        let combined = if merge then set_verified
          (ref_verified existing || ref_verified value) existing else value in
        entries := (key, combined) :: List.remove_assoc key !entries
    | None ->
        order := !order @ [key];
        entries := (key, value) :: !entries in
  List.iter (fun item -> add_or_merge item true) a_items;
  List.iter (fun item -> add_or_merge item true) e_items;
  List.map (fun key -> List.assoc key !entries) !order

let merge_causal_links a_items e_items =
  let entries = ref [] in
  let order = ref [] in
  List.iter (fun link ->
    let key = link_key link in
    if List.assoc_opt key !entries = None then order := !order @ [key];
    entries := (key, link) :: List.remove_assoc key !entries) (a_items @ e_items);
  List.map (fun key -> List.assoc key !entries) !order

let resolve_context explicit ambient untrusted_explicit =
  if explicit = None && ambient = None then raise_invalid "no context provided";
  let a = Option.map validate_snapshot ambient in
  let e = Option.map (validate_snapshot_internal untrusted_explicit) explicit in
  match a, e with
  | Some a_value, None -> a_value
  | None, Some e_value -> e_value
  | Some a_value, Some e_value ->
      List.iter (fun key ->
        match string_field key a_value, string_field key e_value with
        | Some left, Some right when left <> right ->
            raise_conflict ("explicit and ambient disagree on " ^ key)
        | _ -> ()) ["runId"; "rootRunId"; "sessionId"; "parentRunId"];
      List.iter (fun key ->
        match lookup_field key a_value, lookup_field key e_value with
        | Some left, Some right when ref_key left <> ref_key right ->
            raise_conflict ("explicit and ambient disagree on " ^ key)
        | _ -> ())
        ["scopeRef"; "correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
      let fields = ref (fields_of a_value) in
      List.iter (fun key ->
        if not (has_field key (Object !fields)) then
          match lookup_field key e_value with
          | Some item -> fields := put_field key item !fields
          | None -> ()) ["runId"; "rootRunId"; "sessionId"; "parentRunId"];
      List.iter (fun key ->
        match lookup_field key e_value with
        | Some item -> fields := put_field key item !fields
        | None ->
            match lookup_field key a_value with
            | Some item -> fields := put_field key item !fields
            | None -> ()) ["actionId"; "attemptId"];
      List.iter (fun key ->
        match lookup_field key a_value, lookup_field key e_value with
        | Some left, Some right -> fields := put_field key (merge_ref_pair left right) !fields
        | None, Some right -> fields := put_field key right !fields
        | _ -> ())
        ["scopeRef"; "correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
      let array_of key value = match lookup_field key value with
        | Some (Array items) -> items
        | _ -> [] in
      let merged_domain = merge_domain_refs
        (array_of "domainRefs" a_value) (array_of "domainRefs" e_value) in
      (match merged_domain with
       | [] -> fields := remove_field "domainRefs" !fields
       | items -> fields := put_field "domainRefs" (Array items) !fields);
      let merged_links = merge_causal_links
        (array_of "causalLinks" a_value) (array_of "causalLinks" e_value) in
      (match merged_links with
       | [] -> fields := remove_field "causalLinks" !fields
       | items -> fields := put_field "causalLinks" (Array items) !fields);
      validate_snapshot (Object !fields)
  | None, None -> raise_invalid "no context provided"

let project snapshot include_scope include_domain =
  let validated = validate_snapshot snapshot in
  let result = ref [("specVersion", String spec_version)] in
  List.iter (fun key ->
    match lookup_field key validated with
    | Some item -> result := put_field key item !result
    | None -> ())
    ["runId"; "rootRunId"; "parentRunId"; "actionId"; "attemptId"; "sessionId"];
  List.iter (fun key ->
    match lookup_field key validated with
    | Some item -> result := put_field key (project_ref_value item) !result
    | None -> ())
    ["correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
  if include_scope then
    (match lookup_field "scopeRef" validated with
     | Some item -> result := put_field "scopeRef" (project_ref_value item) !result
     | None -> ());
  if include_domain then
    (match lookup_field "domainRefs" validated with
     | Some (Array items) ->
         result := put_field "domainRefs"
           (Array (List.map project_ref_value items)) !result
     | _ -> ());
  (match lookup_field "causalLinks" validated with
   | Some (Array links) ->
       let projected = List.map (fun link ->
         let link_type = match lookup_field "type" link with Some item -> item | None -> Null in
         let target = match lookup_field "target" link with
           | Some item -> project_ref_value item
           | None -> Object [] in
         Object [("type", link_type); ("target", target)]) links in
       result := put_field "causalLinks" (Array projected) !result
   | _ -> ());
  Object !result
