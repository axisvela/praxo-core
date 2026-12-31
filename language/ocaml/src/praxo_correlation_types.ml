open Praxo_types

exception Correlation_error of string * string

let invalid_code = "AGENT_CORRELATION_INVALID"
let conflict_code = "AGENT_CORRELATION_CONFLICT"
let spec_version = "0.5.0"
let profile_name = "execution-correlation"
let propagation_version = "0.5.0"
let propagation_kind = "praxo/correlation"
let mcp_meta_key = "praxo.correlation/0.5.0"

let raise_invalid detail = raise (Correlation_error (invalid_code, detail))
let raise_conflict detail = raise (Correlation_error (conflict_code, detail))

let is_object = function Object _ -> true | _ -> false
let fields_of = function Object fields -> fields | _ -> []
let lookup_field key value = Praxo_json.field key value
let has_field key value = match lookup_field key value with Some _ -> true | None -> false
let string_field key value = match lookup_field key value with Some (String text) -> Some text | _ -> None

let put_field key item fields =
  if List.exists (fun (name, _) -> name = key) fields then
    List.map (fun (name, value) -> if name = key then (key, item) else (name, value)) fields
  else fields @ [(key, item)]

let remove_field key fields = List.filter (fun (name, _) -> name <> key) fields

let has_control text =
  let found = ref false in
  String.iter (fun c -> let code = Char.code c in if code < 32 || code == 127 then found := true) text;
  !found

let utf8_length text =
  let count = ref 0 in
  String.iter (fun c -> if Char.code c land 0xc0 <> 0x80 then incr count) text;
  !count

let trim_space text =
  let is_space = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false in
  let n = String.length text in
  let start = ref 0 and finish = ref n in
  while !start < n && is_space text.[!start] do incr start done;
  while !finish > !start && is_space text.[!finish - 1] do decr finish done;
  String.sub text !start (!finish - !start)

let json_truthy = function
  | Null -> false
  | Bool flag -> flag
  | String text -> String.length text > 0
  | Number number -> number <> 0.0
  | Array items -> items <> []
  | Object fields -> fields <> []

let canonical_json value =
  let buffer = Buffer.create 64 in
  let quote text =
    Buffer.add_char buffer '"';
    String.iter (fun c ->
      match c with
      | '"' -> Buffer.add_string buffer "\\\""
      | '\\' -> Buffer.add_string buffer "\\\\"
      | '\b' -> Buffer.add_string buffer "\\b"
      | '\012' -> Buffer.add_string buffer "\\f"
      | '\n' -> Buffer.add_string buffer "\\n"
      | '\r' -> Buffer.add_string buffer "\\r"
      | '\t' -> Buffer.add_string buffer "\\t"
      | _ when Char.code c < 32 ->
          Buffer.add_string buffer (Printf.sprintf "\\u%04x" (Char.code c))
      | _ -> Buffer.add_char buffer c) text;
    Buffer.add_char buffer '"'
  in
  let rec render = function
    | Null -> Buffer.add_string buffer "null"
    | Bool true -> Buffer.add_string buffer "true"
    | Bool false -> Buffer.add_string buffer "false"
    | String text -> quote text
    | Number number -> Buffer.add_string buffer (Printf.sprintf "%.17g" number)
    | Array items ->
        Buffer.add_char buffer '[';
        List.iteri (fun index item ->
          if index > 0 then Buffer.add_char buffer ',';
          render item) items;
        Buffer.add_char buffer ']'
    | Object fields ->
        let deduped = List.fold_left (fun acc (key, item) ->
          (key, item) :: List.remove_assoc key acc) [] fields in
        let sorted = List.sort (fun (a, _) (b, _) -> compare a b) deduped in
        Buffer.add_char buffer '{';
        List.iteri (fun index (key, item) ->
          if index > 0 then Buffer.add_char buffer ',';
          quote key;
          Buffer.add_char buffer ':';
          render item) sorted;
        Buffer.add_char buffer '}'
  in
  render value;
  Buffer.contents buffer

let byte_length = function
  | String text -> String.length text
  | value -> String.length (canonical_json value)

let is_lower c = c >= 'a' && c <= 'z'
let is_upper c = c >= 'A' && c <= 'Z'
let is_digit c = c >= '0' && c <= '9'
let is_alnum c = is_lower c || is_upper c || is_digit c

let all_chars predicate text =
  let ok = ref true in
  String.iter (fun c -> if not (predicate c) then ok := false) text;
  !ok

let valid_id_text value =
  if String.length value = 0 || value <> trim_space value then
    raise_invalid "id must be a non-empty trimmed string";
  if utf8_length value > 128 || has_control value then
    raise_invalid "id exceeds length or contains control characters";
  if not (all_chars (fun c -> is_alnum c || c = '.' || c = '_' || c = ':' || c = '-') value) then
    raise_invalid "id format rejected";
  value

let valid_id_json = function
  | String text -> valid_id_text text
  | _ -> raise_invalid "id must be a non-empty trimmed string"

let valid_session_id_text value =
  if String.length value = 0 || utf8_length value > 128 || value <> trim_space value || has_control value then
    raise_invalid "sessionId invalid";
  value

let valid_source value =
  let n = String.length value in
  n >= 1 && n <= 64 &&
  (is_lower value.[0] || is_digit value.[0]) &&
  all_chars (fun c -> is_lower c || is_digit c || c = '.' || c = '_' || c = '-') (String.sub value 1 (n - 1))

let valid_ref_type value =
  let n = String.length value in
  n >= 1 && n <= 64 && is_lower value.[0] &&
  all_chars is_alnum (String.sub value 1 (n - 1))

let ref_types = [
  "scope"; "correlation"; "session"; "process"; "checkpoint"; "run"; "event";
  "namespace"; "registryAgent"; "principal"; "instance"; "policyEvaluation";
  "policyDecision"; "approval"; "grant"; "humanDecision"; "effect"; "receipt";
  "operation"; "twin"; "assertion"; "snapshot"; "sandbox"; "external"
]

let causal_edges = [
  ("triggered-by", ["event"; "operation"; "process"]);
  ("retry-of", ["run"; "operation"]);
  ("resume-of", ["run"; "checkpoint"]);
  ("compensates", ["effect"; "operation"]);
  ("authorized-by", ["policyDecision"]);
  ("approved-by", ["approval"]);
  ("human-decided-by", ["humanDecision"]);
  ("evaluated-by", ["policyEvaluation"]);
  ("observes", ["effect"; "receipt"; "assertion"]);
  ("links-run", ["run"])
]

let effect_certainties = ["not-started"; "proven-no-effect"; "committed"; "unknown"]
let world_state_kinds = ["observed"; "reported"; "derived"; "inferred"; "predicted"; "simulated"]
let world_basis_statuses = ["ready"; "stale"; "unknown"; "conflicted"]
let real_basis_allowed_kinds = ["observed"; "reported"; "derived"]

let allowed_ref_keys = ["source"; "type"; "id"; "version"; "verified"]

let validate_ref value expected_types untrusted =
  if not (is_object value) then raise_invalid "ref must be an object";
  let fields = fields_of value in
  List.iter (fun (key, _) ->
    if not (List.mem key allowed_ref_keys) then raise_invalid "ref contains unknown fields") fields;
  let source = match lookup_field "source" value with
    | Some (String text) when valid_source text -> text
    | _ -> raise_invalid "ref source invalid" in
  let ref_type = match lookup_field "type" value with
    | Some (String text) when valid_ref_type text && List.mem text ref_types -> text
    | _ -> raise_invalid "ref type not in frozen enum" in
  (match expected_types with
   | Some allowed when not (List.mem ref_type allowed) ->
       raise_invalid "ref type not allowed for this field or edge"
   | _ -> ());
  let identifier = match lookup_field "id" value with
    | Some (String text)
      when String.length text > 0 && text = trim_space text &&
           utf8_length text <= 256 && not (has_control text) -> text
    | _ -> raise_invalid "ref id invalid" in
  let version_fields = match lookup_field "version" value with
    | None -> []
    | Some (String text)
      when String.length text > 0 && utf8_length text <= 64 && not (has_control text) ->
        [("version", String text)]
    | _ -> raise_invalid "ref version invalid" in
  let verified = match lookup_field "verified" value with
    | None -> false
    | Some (Bool flag) -> flag
    | _ -> raise_invalid "ref verified must be a boolean" in
  let effective = if untrusted then false else verified in
  Object ([("source", String source); ("type", String ref_type);
           ("id", String identifier)] @ version_fields @ [("verified", Bool effective)])

let project_ref_value value =
  let source = match lookup_field "source" value with Some item -> item | None -> Null in
  let ref_type = match lookup_field "type" value with Some item -> item | None -> Null in
  let identifier = match lookup_field "id" value with Some item -> item | None -> Null in
  let fields = [("source", source); ("type", ref_type); ("id", identifier)] in
  let fields = match lookup_field "version" value with
    | Some version -> fields @ [("version", version)]
    | None -> fields in
  Object fields

let project_ref value = project_ref_value (validate_ref value None false)

let ref_key value =
  let pick key = match string_field key value with Some text -> text | None -> "" in
  let version = match string_field "version" value with Some text -> Some text | None -> None in
  (pick "source", pick "type", pick "id", version)

let link_key value =
  let link_type = match string_field "type" value with Some text -> text | None -> "" in
  let target = match lookup_field "target" value with Some item -> item | None -> Object [] in
  (link_type, ref_key target)

let validate_link value untrusted =
  if not (is_object value) then raise_invalid "causal link must have exactly type and target";
  let fields = fields_of value in
  let names = List.sort compare (List.map fst fields) in
  if names <> ["target"; "type"] then raise_invalid "causal link must have exactly type and target";
  let link_type = match lookup_field "type" value with
    | Some (String text) -> text
    | _ -> raise_invalid "causal edge type not in frozen enum" in
  let allowed = match List.assoc_opt link_type causal_edges with
    | Some types -> types
    | None -> raise_invalid "causal edge type not in frozen enum" in
  let target = match lookup_field "target" value with
    | Some raw -> validate_ref raw (Some allowed) untrusted
    | None -> raise_invalid "causal link must have exactly type and target" in
  Object [("type", String link_type); ("target", target)]

let snapshot_fields = [
  "runId"; "rootRunId"; "parentRunId"; "actionId"; "attemptId"; "sessionId";
  "scopeRef"; "correlationRef"; "sessionRef"; "processRef"; "checkpointRef";
  "domainRefs"; "causalLinks"
]
let snapshot_string_fields = ["runId"; "rootRunId"; "parentRunId"; "actionId"; "attemptId"; "sessionId"]
let snapshot_ref_fields = [
  ("scopeRef", ["scope"]);
  ("correlationRef", ["correlation"]);
  ("sessionRef", ["session"]);
  ("processRef", ["process"]);
  ("checkpointRef", ["checkpoint"])
]

let dedupe_by key_fn items =
  let rec loop seen acc = function
    | [] -> List.rev acc
    | item :: rest ->
        let key = key_fn item in
        if List.mem key seen then loop seen acc rest
        else loop (key :: seen) (item :: acc) rest
  in
  loop [] [] items

let validate_snapshot_internal untrusted value =
  if not (is_object value) then raise_invalid "snapshot must be an object";
  let fields = fields_of value in
  List.iter (fun (key, _) ->
    if not (List.mem key snapshot_fields) then raise_invalid "snapshot contains unknown fields") fields;
  let result = ref [] in
  List.iter (fun key ->
    match lookup_field key value with
    | None -> ()
    | Some item ->
        let validated = if key = "sessionId" then match item with
          | String text -> String (valid_session_id_text text)
          | _ -> raise_invalid "sessionId invalid"
        else String (valid_id_json item) in
        result := put_field key validated !result) snapshot_string_fields;
  (match string_field "runId" (Object !result), string_field "parentRunId" (Object !result) with
   | Some run_id, Some parent_id when run_id = parent_id ->
       raise_invalid "run cannot be its own parent"
   | _ -> ());
  List.iter (fun (key, allowed) ->
    match lookup_field key value with
    | None -> ()
    | Some Null -> raise_invalid (key ^ " must be omitted when absent, not null")
    | Some raw ->
        let validated = validate_ref raw (Some allowed) untrusted in
        result := put_field key validated !result) snapshot_ref_fields;
  (match lookup_field "domainRefs" value with
   | None -> ()
   | Some (Array items) ->
       if List.length items > 32 then raise_invalid "domainRefs exceeds limit";
       let validated = List.map (fun item -> validate_ref item None untrusted) items in
       let deduped = dedupe_by ref_key validated in
       if deduped <> [] then result := put_field "domainRefs" (Array deduped) !result
   | Some _ -> raise_invalid "domainRefs exceeds limit");
  (match lookup_field "causalLinks" value with
   | None -> ()
   | Some (Array items) ->
       if List.length items > 16 then raise_invalid "causalLinks exceeds limit";
       let validated = List.map (fun item -> validate_link item untrusted) items in
       let deduped = dedupe_by link_key validated in
       if deduped <> [] then result := put_field "causalLinks" (Array deduped) !result
   | Some _ -> raise_invalid "causalLinks exceeds limit");
  let snapshot = Object !result in
  if byte_length snapshot > 4096 then raise_invalid "snapshot exceeds byte budget";
  snapshot

let validate_snapshot value = validate_snapshot_internal false value
let validate_snapshot_untrusted value = validate_snapshot_internal true value

let require_string_field key value message =
  match string_field key value with
  | Some text when String.length text > 0 -> text
  | _ -> raise_invalid message

let () = Random.self_init ()

let new_id () =
  let bytes = Array.init 16 (fun _ -> Random.int 256) in
  bytes.(6) <- (bytes.(6) land 0x0f) lor 0x40;
  bytes.(8) <- (bytes.(8) land 0x3f) lor 0x80;
  let hex_byte value = Printf.sprintf "%02x" value in
  let group start count =
    let buffer = Buffer.create (count * 2) in
    for index = start to start + count - 1 do
      Buffer.add_string buffer (hex_byte bytes.(index))
    done;
    Buffer.contents buffer in
  String.concat "-" [
    group 0 4; group 4 2; group 6 2; group 8 2; group 10 6
  ]
