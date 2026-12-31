open Praxo_types
open Praxo_correlation_types

let is_lower_hex c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
let hex_value c = if c >= '0' && c <= '9' then Char.code c - Char.code '0'
  else Char.code c - Char.code 'a' + 10
let is_zero_hex text = String.length text > 0 && all_chars (fun c -> c = '0') text

let split_on delimiter text =
  let n = String.length text in
  let rec loop start acc =
    if start > n then List.rev acc
    else
      let rec find index =
        if index >= n then (String.sub text start (n - start), None)
        else if text.[index] = delimiter then
          (String.sub text start (index - start), Some (index + 1))
        else find (index + 1) in
      match find start with
      | part, None -> List.rev (part :: acc)
      | part, Some next -> loop next (part :: acc) in
  loop 0 []

let parse_traceparent_text text =
  if utf8_length text > 55 then
    raise_invalid "traceparent must be a string of at most 55 characters";
  match split_on '-' text with
  | [version; trace_id; span_id; flags]
    when version = "00" && String.length trace_id = 32 && all_chars is_lower_hex trace_id
         && String.length span_id = 16 && all_chars is_lower_hex span_id
         && String.length flags = 2 && all_chars is_lower_hex flags ->
      if is_zero_hex trace_id then raise_invalid "traceparent trace-id must not be all zero";
      if is_zero_hex span_id then raise_invalid "traceparent parent-id must not be all zero";
      let flags_value = hex_value flags.[0] * 16 + hex_value flags.[1] in
      (trace_id, span_id, flags, flags_value land 1 = 1)
  | _ -> raise_invalid "traceparent must be strict lowercase version 00"

let validate_traceparent value = match value with
  | String text ->
      let trace_id, span_id, flags, sampled = parse_traceparent_text text in
      Object [
        ("version", String "00");
        ("traceId", String trace_id);
        ("spanId", String span_id);
        ("flags", String flags);
        ("sampled", Bool sampled)
      ]
  | _ -> raise_invalid "traceparent must be a string of at most 55 characters"

let format_traceparent_text trace_id span_id flags =
  let get_string value message = match value with
    | String text -> text
    | _ -> raise_invalid message in
  let trace_id_text = get_string trace_id "trace-id must be 32 lowercase hex characters" in
  if String.length trace_id_text <> 32 || not (all_chars is_lower_hex trace_id_text) then
    raise_invalid "trace-id must be 32 lowercase hex characters";
  if is_zero_hex trace_id_text then raise_invalid "trace-id must not be all zero";
  let span_id_text = get_string span_id "span-id must be 16 lowercase hex characters" in
  if String.length span_id_text <> 16 || not (all_chars is_lower_hex span_id_text) then
    raise_invalid "span-id must be 16 lowercase hex characters";
  if is_zero_hex span_id_text then raise_invalid "span-id must not be all zero";
  let flags_text = get_string flags "trace flags must be 2 lowercase hex characters" in
  if String.length flags_text <> 2 || not (all_chars is_lower_hex flags_text) then
    raise_invalid "trace flags must be 2 lowercase hex characters";
  let formatted = "00-" ^ trace_id_text ^ "-" ^ span_id_text ^ "-" ^ flags_text in
  ignore (parse_traceparent_text formatted);
  formatted

let format_traceparent trace_id span_id flags =
  String (format_traceparent_text trace_id span_id flags)

let valid_legacy_key text =
  let n = String.length text in
  n >= 1 && n <= 256 && is_lower text.[0] &&
  all_chars (fun c -> is_lower c || is_digit c || c = '*' || c = '/' || c = '_' || c = ':' || c = '-')
    (String.sub text 1 (n - 1))

let valid_tenant_key text =
  match String.index_opt text '@' with
  | None -> false
  | Some index ->
      let prefix = String.sub text 0 index in
      let suffix = String.sub text (index + 1) (String.length text - index - 1) in
      let prefix_len = String.length prefix in
      let suffix_len = String.length suffix in
      prefix_len >= 1 && suffix_len >= 1 && suffix_len <= 256 &&
      (is_lower prefix.[0] || is_digit prefix.[0]) &&
      all_chars (fun c -> is_lower c || is_digit c || c = '_' || c = '-')
        (String.sub prefix 1 (prefix_len - 1)) &&
      is_lower suffix.[0] &&
      all_chars (fun c -> is_lower c || is_digit c || c = '_' || c = '*' || c = '-')
        (String.sub suffix 1 (suffix_len - 1))

let valid_tracestate_key text = valid_legacy_key text || valid_tenant_key text

let valid_tracestate_value text =
  let n = String.length text in
  n > 0 && text.[0] <> ' ' && text.[n - 1] <> ' ' &&
  all_chars (fun c ->
    let code = Char.code c in
    code >= 0x20 && code <= 0x7e && c <> ',' && c <> '=') text

let validate_tracestate value = match value with
  | Null -> Array []
  | String text ->
      if has_control text then raise_invalid "tracestate contains control characters";
      if String.length text > 512 then raise_invalid "tracestate exceeds byte limit";
      if trim_space text = "" then raise_invalid "tracestate must not be empty when present";
      let members = split_on ',' text in
      if List.length members > 32 then raise_invalid "tracestate exceeds member limit";
      let seen = ref [] in
      let parsed = List.map (fun member ->
        let item = trim_space member in
        match String.index_opt item '=' with
        | None -> raise_invalid "tracestate member missing '='"
        | Some index ->
            let key = String.sub item 0 index in
            let value = String.sub item (index + 1) (String.length item - index - 1) in
            if not (valid_tracestate_key key) then raise_invalid "tracestate key invalid";
            if List.mem key !seen then raise_invalid "duplicate tracestate key";
            if not (valid_tracestate_value value) then raise_invalid "tracestate value invalid";
            seen := key :: !seen;
            Object [("key", String key); ("value", String value)]) members in
      Array parsed
  | _ -> raise_invalid "tracestate must be a string"

let format_tracestate_items items =
  let render item =
    let key = match string_field "key" item with Some text -> text | None -> "" in
    let value = match string_field "value" item with Some text -> text | None -> "" in
    key ^ "=" ^ value in
  String.concat "," (List.map render items)

let encode_observation trace_id span_id flags tracestate traceparent =
  let trace_id_value, span_id_value, flags_value = match traceparent with
    | Some tp ->
        let parsed = validate_traceparent tp in
        if trace_id <> None || span_id <> None then
          raise_invalid "provide traceparent or trace_id/span_id, not both";
        let pick key = match lookup_field key parsed with Some item -> item | None -> Null in
        (pick "traceId", pick "spanId", pick "flags")
    | None ->
        ((match trace_id with Some item -> item | None -> Null),
         (match span_id with Some item -> item | None -> Null),
         flags) in
  let traceparent_text = format_traceparent_text trace_id_value span_id_value flags_value in
  let fields = [("traceparent", String traceparent_text)] in
  let fields = match tracestate with
    | None -> fields
    | Some state ->
        match validate_tracestate state with
        | Array items when items <> [] ->
            put_field "tracestate" (String (format_tracestate_items items)) fields
        | _ -> fields in
  Object fields

let decode_observation headers =
  if not (is_object headers) then raise_invalid "headers must be an object";
  let lowered = List.fold_left (fun acc (key, value) ->
    match value with
    | String text ->
        if has_control text then raise_invalid "header value contains control characters";
        let lowered_key = String.lowercase_ascii key in
        (lowered_key, text) :: List.remove_assoc lowered_key acc
    | _ -> raise_invalid "header names and values must be strings")
    [] (fields_of headers) in
  let raw_traceparent = match List.assoc_opt "traceparent" lowered with
    | Some text -> text
    | None -> raise_invalid "traceparent header is required" in
  let parsed = validate_traceparent (String raw_traceparent) in
  let parsed_state = match List.assoc_opt "tracestate" lowered with
    | None -> Array []
    | Some raw -> validate_tracestate (String raw) in
  let pick key = match lookup_field key parsed with Some item -> item | None -> Null in
  let state_value = match parsed_state with
    | Array items when items <> [] -> String (format_tracestate_items items)
    | _ -> Null in
  Object [
    ("traceId", pick "traceId");
    ("spanId", pick "spanId");
    ("flags", pick "flags");
    ("sampled", pick "sampled");
    ("tracestate", state_value)
  ]

let encode_envelope snapshot =
  let validated = validate_snapshot snapshot in
  let run_id = require_string_field "runId" validated "propagated snapshot requires runId and rootRunId" in
  let root_run_id = require_string_field "rootRunId" validated "propagated snapshot requires runId and rootRunId" in
  let fields = ref [
    ("kind", String propagation_kind);
    ("version", String propagation_version);
    ("runId", String run_id);
    ("rootRunId", String root_run_id)
  ] in
  (match lookup_field "sessionId" validated with
   | Some item -> fields := put_field "sessionId" item !fields
   | None -> ());
  List.iter (fun key ->
    match lookup_field key validated with
    | Some item -> fields := put_field key (project_ref_value item) !fields
    | None -> ()) ["correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
  (match lookup_field "domainRefs" validated with
   | Some (Array items) ->
       if List.length items > 8 then raise_invalid "domainRefs exceeds propagation limit";
       fields := put_field "domainRefs" (Array (List.map project_ref_value items)) !fields
   | Some _ -> raise_invalid "domainRefs exceeds propagation limit"
   | None -> ());
  (match lookup_field "causalLinks" validated with
   | Some (Array links) ->
       if List.length links > 8 then raise_invalid "causalLinks exceeds propagation limit";
       let projected = List.map (fun link ->
         let link_type = match lookup_field "type" link with Some item -> item | None -> Null in
         let target = match lookup_field "target" link with
           | Some item -> project_ref_value item
           | None -> Object [] in
         Object [("type", link_type); ("target", target)]) links in
       fields := put_field "causalLinks" (Array projected) !fields
   | Some _ -> raise_invalid "causalLinks exceeds propagation limit"
   | None -> ());
  let envelope = Object !fields in
  if byte_length envelope > 4096 then raise_invalid "envelope exceeds byte budget";
  envelope

let clear_ref_verified value = Object (put_field "verified" (Bool false) (fields_of value))
let clear_link_verified link = match lookup_field "target" link with
  | Some target -> Object (put_field "target" (clear_ref_verified target) (fields_of link))
  | None -> link

let decode_envelope value =
  if not (is_object value) then raise_invalid "envelope must be an object";
  let allowed = [
    "kind"; "version"; "runId"; "rootRunId"; "sessionId";
    "correlationRef"; "sessionRef"; "processRef"; "checkpointRef";
    "domainRefs"; "causalLinks"
  ] in
  List.iter (fun (key, _) ->
    if not (List.mem key allowed) then raise_invalid "envelope contains unknown fields")
    (fields_of value);
  (match string_field "kind" value, string_field "version" value with
   | Some kind, Some version when kind = propagation_kind && version = propagation_version -> ()
   | _ -> raise_invalid "envelope kind or version mismatch");
  if byte_length value > 4096 then raise_invalid "envelope exceeds byte budget";
  let snapshot_fields = ref [] in
  List.iter (fun key ->
    match lookup_field key value with
    | Some item -> snapshot_fields := put_field key item !snapshot_fields
    | None -> ()) ["runId"; "rootRunId"; "sessionId"];
  if not (has_field "runId" (Object !snapshot_fields) &&
          has_field "rootRunId" (Object !snapshot_fields)) then
    raise_invalid "envelope requires runId and rootRunId";
  List.iter (fun key ->
    match lookup_field key value with
    | Some item -> snapshot_fields := put_field key item !snapshot_fields
    | None -> ()) ["correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
  List.iter (fun (key, limit) ->
    match lookup_field key value with
    | Some (Array items) ->
        if List.length items > limit then
          raise_invalid ("envelope " ^ key ^ " exceeds propagation limit");
        snapshot_fields := put_field key (Array items) !snapshot_fields
    | Some _ -> raise_invalid ("envelope " ^ key ^ " exceeds propagation limit")
    | None -> ()) [("domainRefs", 8); ("causalLinks", 8)];
  let validated = validate_snapshot_internal true (Object !snapshot_fields) in
  Object (List.map (fun (key, item) ->
    if List.mem key ["correlationRef"; "sessionRef"; "processRef"; "checkpointRef"] then
      (key, clear_ref_verified item)
    else if key = "domainRefs" then
      (key, match item with Array refs -> Array (List.map clear_ref_verified refs) | _ -> item)
    else if key = "causalLinks" then
      (key, match item with Array links -> Array (List.map clear_link_verified links) | _ -> item)
    else (key, item)) (fields_of validated))

let encode_worker snapshot =
  let envelope = encode_envelope snapshot in
  let encoded = canonical_json envelope in
  if String.length encoded > 4096 then raise_invalid "worker envelope exceeds byte budget";
  encoded

let decode_worker payload = match payload with
  | String text ->
      if String.length text > 4096 then raise_invalid "worker envelope exceeds byte budget";
      let data = try Praxo_json.parse_json text with Json_error _ -> raise_invalid "worker payload is not valid JSON" in
      decode_envelope data
  | _ -> raise_invalid "worker payload must be a JSON string"

let encode_mcp_meta snapshot =
  Object [(mcp_meta_key, encode_envelope snapshot)]

let decode_mcp_meta meta =
  if not (is_object meta) then raise_invalid "MCP _meta must be an object";
  match lookup_field mcp_meta_key meta with
  | Some entry -> decode_envelope entry
  | None -> raise_invalid "MCP _meta missing correlation entry"

let take count items =
  let rec loop remaining acc = function
    | [] -> List.rev acc
    | _ when remaining <= 0 -> List.rev acc
    | item :: rest -> loop (remaining - 1) (item :: acc) rest in
  loop count [] items

let adopt_context incoming local_run_id session_id host_scope_ref =
  let validated_incoming = validate_snapshot_untrusted incoming in
  let incoming_run_id = require_string_field "runId" validated_incoming
    "propagated context has no runId" in
  let local_run_id_text = valid_id_json local_run_id in
  if local_run_id_text = incoming_run_id then
    raise_invalid "adopted runId must differ from propagated runId";
  let fields = ref [("runId", String local_run_id_text); ("rootRunId", String local_run_id_text)] in
  (match session_id with
   | Some item -> fields := put_field "sessionId" item !fields
   | None ->
       match lookup_field "sessionId" validated_incoming with
       | Some item -> fields := put_field "sessionId" item !fields
       | None -> ());
  List.iter (fun key ->
    match lookup_field key validated_incoming with
    | Some item ->
        let projected = clear_ref_verified (project_ref_value item) in
        fields := put_field key projected !fields
    | None -> ()) ["correlationRef"; "sessionRef"; "processRef"; "checkpointRef"];
  (match host_scope_ref with
   | Some raw ->
       let scope = validate_ref raw (Some ["scope"]) false in
       fields := put_field "scopeRef" scope !fields
   | None -> ());
  (match lookup_field "domainRefs" validated_incoming with
   | Some (Array refs) ->
       let projected = List.map (fun item ->
         clear_ref_verified (project_ref_value item)) (take 8 refs) in
       fields := put_field "domainRefs" (Array projected) !fields
   | Some _ -> raise_invalid "domainRefs exceeds limit"
   | None -> ());
  let incoming_links = match lookup_field "causalLinks" validated_incoming with
    | Some (Array links) -> links
    | _ -> [] in
  let preserved = List.map (fun link ->
    let link_type = match lookup_field "type" link with Some item -> item | None -> Null in
    let target = match lookup_field "target" link with
      | Some item -> clear_ref_verified (project_ref_value item)
      | None -> Object [] in
    Object [("type", link_type); ("target", target)]) incoming_links in
  let new_link = Object [
    ("type", String "links-run");
    ("target", Object [
      ("source", String "praxo-core"); ("type", String "run");
      ("id", String incoming_run_id); ("verified", Bool false)])] in
  let appended =
    if List.exists (fun item -> link_key item = link_key new_link) preserved then preserved
    else preserved @ [new_link] in
  if List.length appended > 16 then raise_invalid "adopted causalLinks exceed snapshot limit";
  if appended <> [] then fields := put_field "causalLinks" (Array appended) !fields;
  validate_snapshot (Object !fields)

let adopt_worker_context payload local_run_id session_id host_scope_ref =
  adopt_context (decode_worker payload) local_run_id session_id host_scope_ref

let adopt_mcp_context meta local_run_id session_id host_scope_ref =
  adopt_context (decode_mcp_meta meta) local_run_id session_id host_scope_ref
