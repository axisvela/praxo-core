let read_file path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let fail message = raise (Failure message)

let check condition message = if not condition then fail message

let field name = function
  | Praxo_core.Object fields ->
      let rec last = function
        | [] -> None
        | (key, value) :: rest ->
            begin match last rest with
            | Some _ as found -> found
            | None -> if key = name then Some value else None
            end
      in
      last fields
  | _ -> None

let string_field name value =
  match field name value with Some (Praxo_core.String text) -> text | _ -> fail ("missing string " ^ name)

let bool_field name value =
  match field name value with Some (Praxo_core.Bool flag) -> flag | _ -> fail ("missing bool " ^ name)

let array_field name value =
  match field name value with Some (Praxo_core.Array items) -> items | _ -> fail ("missing array " ^ name)

let path_set paths = List.sort_uniq compare paths

let test_json () =
  let node = Praxo_core.parse_json "{\"a\":[true,false,null,{\"b\":\"x\"}],\"n\":1.5}" in
  check (Praxo_core.encode_json node <> "") "encode";
  check (match Praxo_core.parse_json "\"\\u00e9\\ud83d\\ude00\"" with
    | Praxo_core.String value -> String.length value = 6
    | _ -> false) "unicode";
  (try ignore (Praxo_core.parse_json ""); fail "empty accepted" with Praxo_core.Json_error _ -> ());
  (try ignore (Praxo_core.parse_json "{} {}"); fail "trailing accepted" with Praxo_core.Json_error _ -> ());
  (try ignore (Praxo_core.parse_json (String.make 66 '[' ^ "0" ^ String.make 66 ']')); fail "depth accepted" with Praxo_core.Json_error _ -> ());
  (try ignore (Praxo_core.parse_json (String.make 1048577 ' ')); fail "capacity accepted" with Praxo_core.Json_error _ -> ());
  let left = Praxo_core.Object [("x", Praxo_core.Number 1.); ("x", Praxo_core.Number 2.)] in
  let right = Praxo_core.Object [("x", Praxo_core.Number 2.); ("x", Praxo_core.Number 2.)] in
  check (Praxo_core.json_equal left right = Praxo_core.json_equal right left) "duplicate-key equality symmetry";
  check (Praxo_core.json_equal left right) "duplicate-key last value";
  print_endline "test_json passed"

let test_toolcall root =
  let document = Praxo_core.parse_json (read_file (Filename.concat root "vectors/toolcall.json")) in
  let vectors = array_field "vectors" document in
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let content = string_field "content" input in
    let operation = string_field "operation" input in
    if operation = "strip" then
      let stripped = Praxo_core.strip_tool_call_markup content in check (stripped = string_field "text" expect) ("strip vector: " ^ stripped)
    else begin
      match Praxo_core.parse_tool_call content with
      | None -> check (field "nil" expect = Some (Praxo_core.Bool true)) "expected no call"
      | Some call ->
          check (field "nil" expect <> Some (Praxo_core.Bool true)) "unexpected call";
          check (call.Praxo_core.name = string_field "name" expect) "call name";
          check (Praxo_core.json_equal call.Praxo_core.input (match field "input" expect with Some value -> value | None -> fail "expected input")) "call input"
    end) vectors;
  (match Praxo_core.parse_tool_call "<a.one>{}</a.one><b.two>{bad}</b.two>" with None -> () | Some _ -> fail "invalid final block");
  (match Praxo_core.parse_tool_call "{\"name\":\"x\",\"input\":{},\"risk\":42}" with None -> () | Some _ -> fail "typed metadata");
  check (Praxo_core.strip_tool_call_markup "x.y {}" = "x.y {}") "strip preserves plain";
  (match Praxo_core.parse_tool_call "echo {}" with None -> () | Some _ -> fail "plain dotted");
  check (Praxo_core.strip_tool_call_markup "a<tool_call name=\"x\">unfinished" = "a") "unfinished block";
  print_endline "test_toolcall passed"

let test_schema root =
  let document = Praxo_core.parse_json (read_file (Filename.concat root "vectors/jsonschema.json")) in
  let vectors = array_field "vectors" document in
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let schema = match field "schema" input with Some value -> value | None -> fail "schema" in
    let data = match field "data" input with Some value -> value | None -> fail "data" in
    let paths = Praxo_core.validate_schema schema data in
    let valid = bool_field "valid" expect in
    check ((paths = []) = valid) "schema validity";
    if not valid then
      let expected = array_field "errorPaths" expect in
      let expected = List.map (function Praxo_core.String value -> value | _ -> fail "path") expected in
      check (path_set paths = path_set expected) "schema paths") vectors;
  let schema = Praxo_core.parse_json "{\"type\":\"string\",\"pattern\":\"^a+$\"}" in
  let data = Praxo_core.parse_json "\"a\\n\"" in
  check (Praxo_core.validate_schema schema data = ["$"]) "pattern newline";
  (try ignore (Praxo_core.validate_schema (Praxo_core.parse_json "{\"pattern\":\"a(?=b)\"}") (Praxo_core.parse_json "\"a\"")); fail "unsupported pattern accepted" with Praxo_core.Schema_error _ -> ());
  let untyped = Praxo_core.parse_json "{\"enum\":[\"a\",null,{\"x\":1},[1]]}" in
  check (Praxo_core.validate_schema untyped (Praxo_core.parse_json "\"a\"") = []) "untyped enum string";
  check (Praxo_core.validate_schema untyped (Praxo_core.parse_json "null") = []) "untyped enum null";
  check (Praxo_core.validate_schema untyped (Praxo_core.parse_json "{\"x\":1.0}") = []) "untyped enum object";
  check (Praxo_core.validate_schema untyped (Praxo_core.parse_json "[1.0]") = []) "untyped enum array";
  check (Praxo_core.validate_schema untyped (Praxo_core.parse_json "\"b\"") = ["$"]) "untyped enum reject";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"enum\":[]}") (Praxo_core.parse_json "\"b\"") = []) "empty enum";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"type\":\"number\",\"enum\":[1]}") (Praxo_core.parse_json "1.0") = []) "numeric enum";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"type\":\"object\",\"enum\":[{\"x\":1}]}") (Praxo_core.parse_json "{\"x\":1.0}") = []) "object enum";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"type\":\"null\"}") (Praxo_core.parse_json "null") = ["$"]) "unknown type rejects null";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"type\":\"string\",\"pattern\":\"a\"}") (Praxo_core.parse_json "\"ba\"") = []) "unanchored pattern";
  check (Praxo_core.validate_schema (Praxo_core.parse_json "{\"type\":\"string\",\"pattern\":\"^é$\"}") (Praxo_core.parse_json "\"é\"") = []) "unicode pattern";
  let open Praxo_core in
  let check_pattern pattern value expected =
    let schema = Object [ ("type", String "string"); ("pattern", String pattern) ] in
    let errors = validate_schema schema (String value) in
    if expected then
      check (errors = []) ("expected pattern match: " ^ pattern)
    else
      check (errors = ["$"]) ("expected pattern mismatch: " ^ pattern)
  in
  let check_invalid_pattern pattern =
    let schema = Object [ ("type", String "string"); ("pattern", String pattern) ] in
    let rejected =
      try ignore (validate_schema schema (String "aaaa")); false
      with Schema_error _ -> true
    in
    check rejected ("expected invalid pattern: " ^ pattern)
  in
  List.iter (fun (pattern, value) -> check_pattern pattern value true) [
    ("^a+$", "aaa");
    ("^.$", "😀");
    ("^..$", "é你");
    ("^\\d+$", "123");
    ("^\\w+$", "abc_1");
    ("^\\W+$", "é你");
    ("^\\s+$", " \t\n\012\r");
    ("^\\bfoo\\b$", "foo");
    ("^é$", "é");
    ("^[é]$", "é");
    ("^[α-ω]$", "β");
    ("^[^a]$", "é");
    ("^\\x41$", "A");
    ("^a\\.b$", "a.b");
    ("^a+?$", "aaa");
    ("^a{2,3}?$", "aa");
    ("^a{2,}$", "aaaa");
    ("^a{1,1000}$", String.make 1000 'a');
    ("^a+a+a+b$", "aaab");
    ("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$", "com.example.echo.v1");
    ("^(foo|bar)+$", "foobar");
    ("^(ab+c)+$", "abbcabc");
    ("^[a-z]+([0-9]+)?$", "abc123");
    ("^https?://", "https://example.com");
    ("^(?:ab)+$", "abab");
  ];
  List.iter (fun (pattern, value) -> check_pattern pattern value false) [
    ("^a+$", "aaa\n");
    ("^a$", "a\n");
    ("^.$", "\n");
    ("^\\d+$", "٣");
    ("^\\w+$", "café");
    ("^\\W+$", "a");
    ("^\\s+$", "\xC2\xA0");
    ("^\\bfoo\\b$", "éfoo");
    ("^[^a]$", "a");
    ("^a\\.b$", "axb");
    ("^a{2,3}?$", "aaaa");
  ];
  List.iter check_invalid_pattern [
    "(a+)+$"; "(a*)*"; "(a|a)+$"; "(a|aa)+$"; "(a?)+";
    "(\\w+|\\d+)+$"; "a+a+a+a+b"; "(a{2,3})+";
    String.make 40 '(' ^ "a" ^ String.make 40 ')';
    "a(?=b)"; "(?!a)"; "(?<=a)b"; "(?<!a)b"; "(a)\\1";
    "(?i)a"; "(?P<name>a)"; "[[:alpha:]]"; "a++"; "a*+";
    "\\q"; "\\p{L}"; "\\P{L}"; "\\A"; "a\\z"; "\\v"; "\\a";
    "\\x{41}"; "a{1001}"; "a**"; "(?:a"; "a)"; "[abc";
    "[]"; "[^]"; "(a|"; "\\"; "[\\D]"; "[\\b]"; "a{3,2}"; "a{,2}";
  ];
  check (validate_schema (Object [ ("type", String "number"); ("maximum", Number 0.) ])
           (Number 5.) = []) "maximum zero unset";
  check (validate_schema (Object [ ("enum", Array [ String "a" ]) ]) (String "a") = [])
    "bare enum match";
  check (validate_schema (Object [ ("enum", Array [ String "a" ]) ]) (String "b") = ["$"])
    "bare enum reject";
  check (validate_schema (Object [ ("enum", Array [ Number 1. ]) ]) (Number 1.0) = [])
    "numeric enum equality";
  check (validate_schema (Object [ ("enum", Array [ Number 1. ]) ]) (Bool true) = ["$"])
    "numeric enum boolean distinct";
  let unicode_length =
    Object [ ("type", String "string"); ("minLength", Number 2.); ("maxLength", Number 2.) ]
  in
  check (validate_schema unicode_length (String "你好") = []) "unicode length two";
  check (validate_schema unicode_length (String "😀") = ["$"]) "unicode length emoji one";
  let invalid_shapes = [
    Array [];
    Object [ ("type", Number 42.) ];
    Object [ ("required", Bool true) ];
    Object [ ("properties", Array []) ];
    Object [ ("items", Bool false) ];
    Object [ ("minimum", String "x") ];
    Object [ ("minimum", Bool true) ];
    Object [ ("maxLength", String "x") ];
    Object [ ("minLength", Number 1.5) ];
    Object [ ("enum", Object []) ];
    Object [ ("pattern", Number 42.) ];
    Object [ ("properties", Object [ ("absent", Object [ ("type", Number 42.) ]) ]) ];
  ] in
  List.iter (fun schema ->
    let rejected =
      try ignore (validate_schema schema Null); false
      with Schema_error _ -> true
    in
    check rejected "malformed schema accepted") invalid_shapes;
  print_endline "test_schema passed"

let test_manifest root =
  let document = Praxo_core.parse_json (read_file (Filename.concat root "vectors/plugin.json")) in
  let vectors = array_field "vectors" document in
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let raw = match field "raw" input with
      | Some (Praxo_core.String value) -> value
      | _ -> Praxo_core.encode_json (match field "manifest" input with Some value -> value | None -> fail "manifest")
    in
    match Praxo_core.validate_manifest raw with
    | None -> check (not (bool_field "valid" expect)) "unexpected invalid manifest"
    | Some manifest ->
        check (bool_field "valid" expect) "unexpected valid manifest";
        (match field "id" expect with Some (Praxo_core.String id) -> check (string_field "id" manifest = id) "manifest id" | _ -> ());
        (match field "kind" expect with Some (Praxo_core.String kind) -> check (string_field "kind" manifest = kind) "manifest kind" | _ -> ())) vectors;
  check (Praxo_core.validate_manifest "{} {}" = None) "trailing manifest";
  check (Praxo_core.validate_manifest "" = None) "empty manifest";
  print_endline "test_manifest passed"

let bool_or name value fallback = match field name value with Some (Praxo_core.Bool flag) -> flag | _ -> fallback

let int_field name value =
  match field name value with Some (Praxo_core.Number number) -> int_of_float number | _ -> fail ("missing int " ^ name)

let string_list_field name value =
  List.map (function Praxo_core.String text -> text | _ -> fail ("missing string in " ^ name)) (array_field name value)

let group root name =
  let document = Praxo_core.parse_json (read_file (Filename.concat root ("vectors/" ^ name ^ ".json"))) in
  array_field "vectors" document

let check_code expected thunk =
  try ignore (thunk ()); check (expected = "") ("expected error " ^ expected)
  with Praxo_core.Core_error (code, _) -> check (code = expected) ("error code " ^ code)

let test_memory root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let store = Praxo_core.memory_store () in
    List.iter (fun put ->
      let session = string_field "session" put in
      let record = match field "record" put with Some value -> value | None -> fail "record" in
      ignore (Praxo_core.memory_put store session (Praxo_core.memory_record_make
        (string_field "id" record) (string_field "frame" record) (string_field "content" record)
        (match field "createdAt" record with Some (Praxo_core.String value) -> Some value | _ -> None)))) (array_field "puts" input);
    let records = Praxo_core.memory_search store (string_field "session" input) (string_field "query" input) (int_field "limit" input) in
    let ids = if records = [] then Praxo_core.Null else Praxo_core.Array (List.map (fun item -> Praxo_core.String item.Praxo_core.record_id) records) in
    let contents = if records = [] then Praxo_core.Null else Praxo_core.Array (List.map (fun item -> Praxo_core.String item.Praxo_core.record_content) records) in
    let expected_ids = match field "ids" expect with Some value -> value | None -> Praxo_core.Null in
    let expected_contents = match field "contents" expect with Some value -> value | None -> Praxo_core.Null in
    check (Praxo_core.json_equal ids expected_ids) "memory ids";
    check (Praxo_core.json_equal contents expected_contents) "memory contents") (group root "memory");
  print_endline "test_memory passed"

let test_event root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let events = List.map (fun kind -> Praxo_core.event_make kind "s1" None Praxo_core.Null) (string_list_field "events" input) in
    if string_field "sink" input = "multi" then begin
      let count = max 1 (int_field "sinkCount" input) in
      let sinks = List.init count (fun _ ->
        let types : string list ref = ref [] in
        ((fun event -> types := event.Praxo_core.event_type :: !types), types)) in
      let multi = Praxo_core.multi_sink (List.map fst sinks) in
      List.iter multi events;
      let per_sink = List.map (fun (_, types) -> Praxo_core.Array (List.map (fun item -> Praxo_core.String item) (List.rev !types))) sinks in
      let expected = match field "perSink" expect with Some value -> value | None -> Praxo_core.Null in
      check (Praxo_core.json_equal (Praxo_core.Array per_sink) expected) "perSink"
    end else begin
      let delivered : string list ref = ref [] in
      let sink event = delivered := event.Praxo_core.event_type :: !delivered in
      let predicate = match field "predicateTypes" input with Some _ -> string_list_field "predicateTypes" input | None -> [] in
      let filtered = Praxo_core.filter_sink sink predicate in
      List.iter filtered events;
      let output = if !delivered = [] then Praxo_core.Null else Praxo_core.Array (List.map (fun item -> Praxo_core.String item) (List.rev !delivered)) in
      let expected = match field "delivered" expect with Some value -> value | None -> Praxo_core.Null in
      check (Praxo_core.json_equal output expected) "delivered"
    end) (group root "event");
  print_endline "test_event passed"

let test_stream root =
  let kinds = Praxo_core.Array (List.map (fun kind -> Praxo_core.String kind) Praxo_core.stream_kinds) in
  List.iter (fun vector ->
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    check (Praxo_core.json_equal kinds (match field "kinds" expect with Some value -> value | None -> Praxo_core.Null)) "stream kinds") (group root "stream");
  print_endline "test_stream passed"

let test_checkpoint root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let allow = Praxo_core.checkpoint_allowlist () in
    let registered = match field "registered" input with Some (Praxo_core.Array values) -> values | _ -> [] in
    List.iter (function Praxo_core.String kind -> Praxo_core.checkpoint_register allow kind | _ -> fail "registered") registered;
    let operation = match field "operation" input with Some (Praxo_core.String value) -> value | _ -> "roundtrip" in
    let event_type = string_field "type" input in
    let value = match field "value" input with Some value -> value | None -> Praxo_core.Null in
    if operation = "roundtrip" then begin
      let data = Praxo_core.checkpoint_marshal allow event_type value in
      let decoded = Praxo_core.checkpoint_unmarshal allow data in
      let expected = match field "value" expect with Some value -> value | None -> Praxo_core.Null in
      check (Praxo_core.json_equal decoded expected) "checkpoint value"
    end else begin
      let expected = match field "errorCode" expect with Some (Praxo_core.String value) -> value | _ -> "" in
      check_code expected (fun () ->
        if operation = "marshal" then ignore (Praxo_core.checkpoint_marshal allow event_type value)
        else ignore (Praxo_core.checkpoint_unmarshal allow (Praxo_core.encode_json (Praxo_core.Object [("type", Praxo_core.String event_type); ("data", value)]))))
    end) (group root "checkpoint");
  print_endline "test_checkpoint passed"

let test_policy root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let grants = List.map (fun item -> Praxo_core.path_grant_make (string_field "root" item)
      (match field "access" item with Some (Praxo_core.String value) -> value | _ -> "read")) (array_field "grants" input) in
    let target = string_field "target" input and need = string_field "need" input in
    if bool_or "error" expect false then
      check_code "POLICY_ERROR" (fun () -> ignore (Praxo_core.path_check (Praxo_core.path_checker grants) target need))
    else
      let decision = Praxo_core.path_check (Praxo_core.path_checker grants) target need in
      check (decision.Praxo_core.decision_allowed = bool_field "allowed" expect) "policy allowed") (group root "policy");
  let checker = Praxo_core.path_checker [Praxo_core.path_grant_make "allowed" "read"] in
  List.iter (fun target ->
    check (not (Praxo_core.path_allowed checker target "read")) ("relative escape " ^ target))
    ["../allowed/secret"; "../../allowed/secret"; "x/../../allowed/secret";
     "..\\allowed\\secret"];
  check (Praxo_core.path_allowed checker "other/../allowed/secret" "read") "relative normalization";
  let parent_checker = Praxo_core.path_checker [Praxo_core.path_grant_make "../allowed" "read"] in
  check (Praxo_core.path_allowed parent_checker "../allowed/secret" "read") "relative parent grant";
  check (not (Praxo_core.path_allowed parent_checker "allowed/secret" "read")) "relative parent grant isolation";
  let absolute_checker = Praxo_core.path_checker [Praxo_core.path_grant_make "/allowed" "read"] in
  check (Praxo_core.path_allowed absolute_checker "/../../allowed/secret" "read") "absolute parent normalization";
  let root_checker = Praxo_core.path_checker [Praxo_core.path_grant_make "/" "read"] in
  check (Praxo_core.path_allowed root_checker "/etc/hosts" "read") "filesystem root grant";
  let current_checker = Praxo_core.path_checker [Praxo_core.path_grant_make "." "read"] in
  check (Praxo_core.path_allowed current_checker "local/file" "read") "current directory grant";
  check (not (Praxo_core.path_allowed current_checker "../outside" "read")) "current directory escape";
  print_endline "test_policy passed"

let test_context root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let messages = List.map (fun item -> Praxo_core.text_message (string_field "role" item)
      (match field "content" item with Some (Praxo_core.String value) -> value | _ -> "")) (array_field "messages" input) in
    if string_field "operation" input = "estimate" then
      check (Praxo_core.estimate_tokens messages = int_field "tokens" expect) "context tokens"
    else begin
      let budget_value = match field "budget" input with Some value -> value | None -> Praxo_core.Object [] in
      let budget = Praxo_core.context_budget_make (int_field "maxTokens" budget_value) (int_field "keepRecent" budget_value) in
      let output, ok = Praxo_core.compact_context budget messages in
      check (ok = bool_field "ok" expect) "context ok";
      if ok then begin
        check (Praxo_core.estimate_tokens output = int_field "tokens" expect) "context tokens";
        let wire = Praxo_core.Array (List.map Praxo_core.message_wire output) in
        let expected = match field "messages" expect with Some value -> value | None -> Praxo_core.Null in
        check (Praxo_core.json_equal wire expected) "context messages"
      end
    end) (group root "context");
  print_endline "test_context passed"

let test_middleware root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    match string_field "operation" input with
    | "pii" -> check (Praxo_core.pii_redact (string_field "text" input) = string_field "text" expect) "pii"
    | "pii-value" -> check (Praxo_core.json_equal (Praxo_core.redact_value (match field "value" input with Some value -> value | None -> Praxo_core.Null))
        (match field "value" expect with Some value -> value | None -> Praxo_core.Null)) "pii value"
    | "structured" ->
        let schema = match field "schema" input with Some value -> value | None -> Praxo_core.Object [] in
        let repair = match field "repairOutput" input with Some (Praxo_core.String value) -> Some (fun _ -> value) | _ -> None in
        let output, code = Praxo_core.structured_apply (Praxo_core.structured_output schema (int_field "maxRepairs" input) repair) (string_field "output" input) in
        if bool_field "ok" expect then
          check (output <> None && Option.get output = string_field "output" expect) "structured output"
        else check (code = string_field "errorCode" expect) "structured code"
    | "call-limit" ->
        let limit = Praxo_core.call_limit (int_field "modelLimit" input) (int_field "toolLimit" input) in
        let outcomes = List.map (fun kind ->
          try (if kind = "model" then Praxo_core.call_limit_model limit else Praxo_core.call_limit_tool limit); "ok"
          with Praxo_core.Core_error (code, _) -> code) (string_list_field "calls" input) in
        let expected = match field "outcomes" expect with Some value -> value | None -> Praxo_core.Null in
        check (Praxo_core.json_equal (Praxo_core.Array (List.map (fun item -> Praxo_core.String item) outcomes)) expected) "call limit"
    | "tool-selection" ->
        let selection = Praxo_core.tool_selection (string_list_field "selected" input) in
        let tools = List.map (fun name -> Praxo_core.tool_spec_make name "") (string_list_field "tools" input) in
        let advertised = List.map (fun item -> Praxo_core.String item.Praxo_core.spec_name) (Praxo_core.select_tools selection tools) in
        let expected = match field "advertised" expect with Some value -> value | None -> Praxo_core.Null in
        check (Praxo_core.json_equal (Praxo_core.Array advertised) expected) "advertised";
        let reject = try Praxo_core.check_tool_selected selection (string_field "requested" input); "ok" with Praxo_core.Core_error (code, _) -> code in
        check (reject = string_field "reject" expect) "tool selection reject"
    | "fallback" ->
        let content = string_field "fallbackContent" input in
        let model = Praxo_core.fallback_model (Praxo_core.failing_model ()) (Praxo_core.static_model content) in
        let response = model.Praxo_core.generate (Praxo_core.request_make [] []) in
        check (response.Praxo_core.response_message.Praxo_core.message_content = content) "fallback output"
    | _ -> fail "unknown middleware operation") (group root "middleware");
  print_endline "test_middleware passed"

let test_agent_loop root =
  List.iter (fun vector ->
    let input = match field "input" vector with Some value -> value | None -> fail "input" in
    let expect = match field "expect" vector with Some value -> value | None -> fail "expect" in
    let invocations = ref 0 in
    let tools = List.map (fun item -> Praxo_core.tool_make (string_field "name" item)
      (match field "description" item with Some (Praxo_core.String value) -> value | _ -> "")
      (fun arguments -> incr invocations; arguments)) (match field "tools" input with Some (Praxo_core.Array values) -> values | _ -> []) in
    let script = List.map (fun item ->
      let calls = List.map (fun call -> Praxo_core.tool_invocation_make (string_field "id" call)
        (string_field "name" call) (match field "arguments" call with Some value -> value | None -> Praxo_core.Object []))
        (match field "toolCalls" item with Some (Praxo_core.Array values) -> values | _ -> []) in
      Praxo_core.response_make (Praxo_core.assistant_message
        (match field "content" item with Some (Praxo_core.String value) -> value | _ -> "") calls)
        (Praxo_core.usage_make (match field "inputTokens" item with Some (Praxo_core.Number value) -> int_of_float value | _ -> 0)
                          (match field "outputTokens" item with Some (Praxo_core.Number value) -> int_of_float value | _ -> 0)))
      (array_field "script" input) in
    let event_types : string list ref = ref [] in
    let options = { (Praxo_core.agent_options (Praxo_core.scripted_model script)) with
      Praxo_core.agent_tools = tools;
      agent_events = Some (fun event -> event_types := event.Praxo_core.event_type :: !event_types);
      agent_max_steps = (match field "maxSteps" input with Some (Praxo_core.Number value) -> int_of_float value | _ -> 0);
      agent_max_tokens = (match field "maxTokens" input with Some (Praxo_core.Number value) -> int_of_float value | _ -> 0) } in
    let session_id = "s1" in
    let session = Praxo_core.session_make session_id [] in
    let prompt = match field "prompt" input with Some (Praxo_core.String value) -> value | _ -> "" in
    if bool_or "error" expect false then
      (try ignore (Praxo_core.run_agent options session prompt); fail "unexpected success"
       with Praxo_core.Core_error (code, _) ->
         (match field "errorCode" expect with Some (Praxo_core.String expected) -> check (code = expected) "agent error code" | _ -> ()))
    else begin
      let result = Praxo_core.run_agent options session prompt in
      check (result.Praxo_core.result_output = string_field "output" expect) "agent output";
      check (result.Praxo_core.result_steps = int_field "steps" expect) "agent steps"
    end;
    check (!invocations = int_field "toolInvocations" expect) "agent invocations";
    let events = if !event_types = [] then Praxo_core.Null else Praxo_core.Array (List.map (fun item -> Praxo_core.String item) (List.rev !event_types)) in
    let expected = match field "events" expect with Some value -> value | None -> Praxo_core.Null in
    check (Praxo_core.json_equal events expected) "agent events") (group root "agent-loop");
  print_endline "test_agent_loop passed"

let test_pii_redacted_sink () =
  let delivered = ref None in
  let sink event = delivered := Some event in
  let wrapped = Praxo_core.pii_redacted_sink sink in
  let data = Praxo_core.Object [
    ("email", Praxo_core.String "a@b.com");
    ("nested", Praxo_core.Array [
      Praxo_core.String "b@b.com";
      Praxo_core.Object [("ssn", Praxo_core.String "123-45-6789")];
    ]);
  ] in
  let event = Praxo_core.event_make "tool.call" "s1" (Some "run-1") data in
  wrapped event;
  (match !delivered with
   | Some received ->
       check (Praxo_core.json_equal received.Praxo_core.event_data
         (Praxo_core.Object [
           ("email", Praxo_core.String "[REDACTED:email]");
           ("nested", Praxo_core.Array [
             Praxo_core.String "[REDACTED:email]";
             Praxo_core.Object [("ssn", Praxo_core.String "[REDACTED:ssn]")];
           ]);
         ])) "pii redacted sink data"
   | None -> check false "pii redacted sink delivered");
  check (Praxo_core.json_equal event.Praxo_core.event_data data)
    "pii redacted sink preserves original";

  let deep =
    List.fold_left (fun acc _ ->
      Praxo_core.Object [("nested", acc)])
      (Praxo_core.Object [("email", Praxo_core.String "a@b.com")])
      (List.init 34 (fun index -> index))
  in
  let many = Praxo_core.Object [
    ("items", Praxo_core.Array
      (List.init 4096 (fun _ -> Praxo_core.String "x")));
  ] in
  let large = Praxo_core.Object [
    ("value", Praxo_core.String (String.make ((1 lsl 20) + 1) 'x'));
  ] in
  List.iter (fun bounded_data ->
    let called = ref false in
    let bounded_sink event = called := true; ignore event in
    let wrapped_bounded = Praxo_core.pii_redacted_sink bounded_sink in
    let bounded_event = Praxo_core.event_make "tool.call" "s1" (Some "run-1")
        bounded_data in
    let bounded_code =
      try wrapped_bounded bounded_event; ""
      with Praxo_core.Core_error (code, _) -> code
    in
    check (bounded_code = "POLICY_ERROR") "pii redacted sink bounded error";
    check (not !called) "pii redacted sink skips after rejection") [deep; many; large];
  print_endline "test_pii_redacted_sink passed"

let test_pii_tool_args () =
  let live_args = ref None in
  let request = ref None in
  let count = ref 0 in
  let model = { Praxo_core.generate = (fun req ->
    request := Some req;
    incr count;
    if !count = 1 then
      Praxo_core.response_make
        (Praxo_core.assistant_message "" [
          Praxo_core.tool_invocation_make "c1" "pii"
            (Praxo_core.Object [("email", Praxo_core.String "a@b.com")])])
        (Praxo_core.usage_make 0 0)
    else
      Praxo_core.response_make (Praxo_core.assistant_message "done" []) (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let tool = Praxo_core.tool_make "pii" "Pii" (fun arguments ->
    live_args := Some arguments;
    arguments) in
  let options = { (Praxo_core.agent_options model) with
    Praxo_core.agent_pii = true;
    Praxo_core.agent_tools = [tool];
  } in
  let result = Praxo_core.run_agent options (Praxo_core.session_make "s1" []) "x" in
  check (result.Praxo_core.result_output = "done") "pii tool output";
  check (!live_args = Some (Praxo_core.Object [("email", Praxo_core.String "a@b.com")]))
    "pii live tool args intact";
  (match !request with
   | Some req ->
       let assistant = List.nth req.Praxo_core.request_messages 1 in
       (match assistant.Praxo_core.message_calls with
        | [call] ->
            check (call.Praxo_core.invocation_arguments =
              Praxo_core.Object [("email", Praxo_core.String "[REDACTED:email]")])
              "pii historical tool call args redacted"
        | _ -> check false "pii historical tool call present")
   | None -> check false "pii tool request captured");
  print_endline "test_pii_tool_args passed"

let test_agent_failures () =
  Printexc.record_backtrace true;
  let run_case source fail_failure_sink =
    let original = Failure ("failure from " ^ source) in
    let origin = ref "" in
    let throw () =
      try raise original with error ->
        let trace = Printexc.get_raw_backtrace () in
        origin := Printexc.raw_backtrace_to_string trace;
        Printexc.raise_with_backtrace error trace
    in
    let events = ref [] in
    let failure_data = ref Praxo_core.Null in
    let model = if source = "model" then { Praxo_core.generate = (fun _ -> throw ()); generate_stream = None }
      else if source = "tool" || source = "tool.call" then
        Praxo_core.scripted_model [Praxo_core.response_make
          (Praxo_core.assistant_message "" [Praxo_core.tool_invocation_make "1" "test" Praxo_core.Null])
          (Praxo_core.usage_make 0 0)]
      else Praxo_core.static_model "ok" in
    let options = { (Praxo_core.agent_options model) with
      Praxo_core.agent_tools = [Praxo_core.tool_make "test" "" (fun _ -> if source = "tool" then throw () else Praxo_core.Null)];
      agent_events = Some (fun event ->
        events := !events @ [event.Praxo_core.event_type];
        if event.Praxo_core.event_type = "run.failed" then begin
          failure_data := event.Praxo_core.event_data;
          if fail_failure_sink then failwith "failure sink"
        end;
        if event.Praxo_core.event_type = source then throw ()) } in
    (try ignore (Praxo_core.run_agent options (Praxo_core.session_make "s1" []) "hello");
         fail "agent failure expected"
     with error ->
       let trace = Printexc.raw_backtrace_to_string (Printexc.get_raw_backtrace ()) in
       check (error == original) (source ^ " original exception");
       check (!origin <> "" && List.hd (String.split_on_char '\n' !origin) =
         List.hd (String.split_on_char '\n' trace)) (source ^ " original backtrace"));
    check (List.length (List.filter ((=) "run.failed") !events) = 1) (source ^ " failure event count");
    check (!failure_data = Praxo_core.Object [("error", Praxo_core.String (Printexc.to_string original))])
      (source ^ " failure event data");
    check (List.hd (List.rev !events) = "run.failed") (source ^ " failure event order")
  in
  List.iter (fun source -> run_case source false; run_case source true)
    ["model"; "tool"; "run.started"; "tool.call"; "run.completed"];
  let original = Praxo_core.Core_error ("MODEL_ERROR", "model failed") in
  let failure_data = ref Praxo_core.Null in
  let model = { Praxo_core.generate = (fun _ -> raise original); generate_stream = None } in
  let options = { (Praxo_core.agent_options model) with
    Praxo_core.agent_events = Some (fun event ->
      if event.Praxo_core.event_type = "run.failed" then begin
        failure_data := event.Praxo_core.event_data;
        failwith "failure sink"
      end) } in
  (try ignore (Praxo_core.run_agent options (Praxo_core.session_make "s1" []) "hello");
       fail "core error expected"
   with error -> check (error == original) "original core error");
  check (!failure_data = Praxo_core.Object [("error", Praxo_core.String "model failed")])
    "core error failure event data";
  print_endline "test_agent_failures passed"

let test_agent_middleware () =
  let selected_calls = ref 0 in
  let secret_calls = ref 0 in
  let model = { Praxo_core.generate = (fun request ->
    let names = List.map (fun spec -> spec.Praxo_core.spec_name) request.Praxo_core.request_tools in
    check (names = ["echo"]) "agent selected specs";
    if List.length request.Praxo_core.request_messages = 1 then
      Praxo_core.response_make
        (Praxo_core.assistant_message "" [Praxo_core.tool_invocation_make "c1" "echo" (Praxo_core.Object [])])
        (Praxo_core.usage_make 0 0)
    else
      Praxo_core.response_make (Praxo_core.assistant_message "done" []) (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let options = { (Praxo_core.agent_options model) with
    Praxo_core.agent_tools = [
      Praxo_core.tool_make "echo" "Echo" (fun arguments -> incr selected_calls; arguments);
      Praxo_core.tool_make "secret" "Secret" (fun arguments -> incr secret_calls; arguments)
    ];
    Praxo_core.agent_tool_selection = Some (Praxo_core.tool_selection ["echo"]);
  } in
  let result = Praxo_core.run_agent options (Praxo_core.session_make "s1" []) "use" in
  check (result.Praxo_core.result_output = "done") "agent tool selection output";
  check (!selected_calls = 1 && !secret_calls = 0) "agent tool selection calls";

  let captured = ref [] in
  let pii_model = { Praxo_core.generate = (fun request ->
    captured := request :: !captured;
    Praxo_core.response_make (Praxo_core.assistant_message "a@b.com" []) (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let history = { (Praxo_core.text_message "user" "a@b.com") with
    Praxo_core.message_blocks = [Praxo_core.content_block_make "text" (Some "123-45-6789")] } in
  let pii_options = { (Praxo_core.agent_options pii_model) with
    Praxo_core.agent_pii = true;
    Praxo_core.agent_system_prompt = "a@b.com";
  } in
  let pii_result = Praxo_core.run_agent pii_options (Praxo_core.session_make "s1" [history]) "a@b.com" in
  check (pii_result.Praxo_core.result_output = "a@b.com") "pii output";
  let request = List.hd !captured in
  let contents = List.map (fun message -> message.Praxo_core.message_content) request.Praxo_core.request_messages in
  check (contents = ["[REDACTED:email]"; "[REDACTED:email]"; "[REDACTED:email]"]) "pii request contents";
  let blocks = (List.nth request.Praxo_core.request_messages 1).Praxo_core.message_blocks in
  check (List.exists (fun block -> block.Praxo_core.block_text = Some "[REDACTED:ssn]") blocks) "pii block";

  let schema = Praxo_core.Object [
    ("type", Praxo_core.String "object");
    ("required", Praxo_core.Array [Praxo_core.String "name"]);
    ("properties", Praxo_core.Object [("name", Praxo_core.Object [("type", Praxo_core.String "string")])])
  ] in
  let config = Praxo_core.structured_output schema 1 (Some (fun _ -> "{\"name\":\"fixed\"}")) in
  let structured_options = { (Praxo_core.agent_options (Praxo_core.static_model "bad")) with
    Praxo_core.agent_structured_output = Some config } in
  let structured_result = Praxo_core.run_agent structured_options (Praxo_core.session_make "s1" []) "x" in
  check (structured_result.Praxo_core.result_output = "{\"name\":\"fixed\"}") "structured repaired output";

  let limit_model = { Praxo_core.generate = (fun _ ->
    Praxo_core.response_make
      (Praxo_core.assistant_message "" [
        Praxo_core.tool_invocation_make "1" "echo" (Praxo_core.Object []);
        Praxo_core.tool_invocation_make "2" "echo" (Praxo_core.Object [])
      ])
      (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let tool_limit_options = { (Praxo_core.agent_options limit_model) with
    Praxo_core.agent_tools = [Praxo_core.tool_make "echo" "Echo" (fun arguments -> arguments)];
    Praxo_core.agent_call_limit = Some (Praxo_core.call_limit 0 1);
  } in
  let tool_code =
    try ignore (Praxo_core.run_agent tool_limit_options (Praxo_core.session_make "s1" []) "x"); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (tool_code = "AGENT_TOOL_CALL_LIMIT") "tool call limit";

  let model_limit_model = { Praxo_core.generate = (fun _ ->
    Praxo_core.response_make
      (Praxo_core.assistant_message "" [Praxo_core.tool_invocation_make "1" "echo" (Praxo_core.Object [])])
      (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let model_limit_options = { (Praxo_core.agent_options model_limit_model) with
    Praxo_core.agent_tools = [Praxo_core.tool_make "echo" "Echo" (fun arguments -> arguments)];
    Praxo_core.agent_call_limit = Some (Praxo_core.call_limit 1 0);
  } in
  let model_code =
    try ignore (Praxo_core.run_agent model_limit_options (Praxo_core.session_make "s1" []) "x"); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (model_code = "AGENT_MODEL_CALL_LIMIT") "model call limit";

  let effects = ref 0 in
  let preflight_model = { Praxo_core.generate = (fun _ ->
    Praxo_core.response_make
      (Praxo_core.assistant_message "" [
        Praxo_core.tool_invocation_make "1" "echo" (Praxo_core.Object []);
        Praxo_core.tool_invocation_make "2" "forbidden" (Praxo_core.Object [])
      ])
      (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let preflight_options = { (Praxo_core.agent_options preflight_model) with
    Praxo_core.agent_tools = [
      Praxo_core.tool_make "echo" "Echo" (fun arguments -> incr effects; arguments);
      Praxo_core.tool_make "forbidden" "Forbidden" (fun arguments -> incr effects; arguments)
    ];
    Praxo_core.agent_allowed_tools = ["echo"];
  } in
  let preflight_code =
    try ignore (Praxo_core.run_agent preflight_options (Praxo_core.session_make "s1" []) "x"); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (preflight_code = "AGENT_TOOL_NOT_ALLOWED") "agent preflight error";
  check (!effects = 0) "agent preflight prevents partial effects";
  print_endline "test_agent_middleware passed"

let test_agent_hitl () =
  let visibility arguments =
    match field "visibility" arguments with
    | Some (Praxo_core.String value) -> value
    | _ -> ""
  in
  let allow_public actions action =
    actions := !actions @
      [(action.Praxo_core.action_kind, action.action_tool_name,
        visibility action.action_arguments)];
    if action.action_kind = "model.generate" then Praxo_core.decision_make true ""
    else if action.action_kind = "tool.invoke" then
      if action.action_tool_name = "write_note" &&
         visibility action.action_arguments = "public" then
        Praxo_core.decision_make true "only public notes are permitted"
      else Praxo_core.decision_make false "only public notes are permitted"
    else Praxo_core.decision_make false "unsupported action"
  in
  let run ?(echo_tool = false) ?action_policy ?decision ?approval
      ?(interrupt_on = ["write_note"]) () =
    let effects = ref 0 in
    let actions = ref [] in
    let model = { Praxo_core.generate = (fun request ->
      match List.rev request.Praxo_core.request_messages with
      | message :: _ when message.Praxo_core.message_role = "tool" ->
          let output = if echo_tool then message.Praxo_core.message_content else "done" in
          Praxo_core.response_make (Praxo_core.assistant_message output [])
            (Praxo_core.usage_make 0 0)
      | _ ->
          Praxo_core.response_make
            (Praxo_core.assistant_message ""
               [Praxo_core.tool_invocation_make "write-note-1" "write_note"
                  (Praxo_core.Object [
                    ("text", Praxo_core.String "hello");
                    ("visibility", Praxo_core.String "public")])])
            (Praxo_core.usage_make 0 0));
      generate_stream = None;
    } in
    let tool = Praxo_core.tool_make "write_note"
      "Write a short note with the requested visibility."
      (fun _ -> incr effects; Praxo_core.String "written") in
    let events = ref [] in
    let options = { (Praxo_core.agent_options model) with
      Praxo_core.agent_tools = [tool];
      agent_allowed_tools = ["write_note"];
      agent_action_policy =
        (match action_policy with
         | Some policy -> Some policy
         | None -> Some (allow_public actions));
      agent_interrupt_on = interrupt_on;
      agent_on_interrupt_decision = decision;
      agent_on_interrupt = approval;
      agent_max_steps = 3;
      agent_events = Some (fun event -> events := !events @ [event.Praxo_core.event_type]) } in
    let outcome =
      try Ok (Praxo_core.run_agent options (Praxo_core.session_make "hitl" []) "Write a note.")
      with Praxo_core.Core_error (code, message) -> Error (code, message)
    in
    (outcome, !effects, !actions, !events)
  in
  let seen = ref None in
  let outcome, effects, _, events = run ~decision:(fun interrupt ->
      seen := Some (interrupt.Praxo_core.interrupt_run_id,
        interrupt.interrupt_session_id,
        interrupt.interrupt_call.Praxo_core.invocation_name,
        visibility interrupt.interrupt_call.Praxo_core.invocation_arguments);
      Praxo_core.interrupt_decision_make Praxo_core.interrupt_approve) () in
  (match outcome with
   | Ok result -> check (result.Praxo_core.result_output = "done") "hitl approve output"
   | Error (code, _) -> fail ("hitl approve failed: " ^ code));
  check (effects = 1) "hitl approve effects";
  check (match !seen with
    | Some (run_id, session_id, name, value) ->
        run_id <> "" && session_id = "hitl" && name = "write_note" && value = "public"
    | None -> false) "hitl interrupt payload";
  check (events = ["run.started"; "tool.interrupt"; "tool.call"; "run.completed"])
    "hitl approve events";

  let outcome, effects, actions, _ = run ~decision:(fun _ ->
      Praxo_core.interrupt_decision_make
        ~arguments:(Praxo_core.Object [
          ("text", Praxo_core.String "hello");
          ("visibility", Praxo_core.String "private")])
        Praxo_core.interrupt_edit) () in
  (match outcome with
   | Error ("AGENT_POLICY_DENIED", _) -> ()
   | _ -> fail "hitl edit should be denied by reauthorization");
  check (effects = 0) "hitl edit effects";
  let tool_actions = List.filter (fun (kind, name, _) ->
    kind = "tool.invoke" && name = "write_note") actions in
  check (List.length tool_actions = 2) "hitl edit reauthorization count";
  (match List.nth tool_actions 0 with
   | (_, _, value) -> check (value = "public") "hitl edit initial authorization");
  (match List.nth tool_actions 1 with
   | (_, _, value) -> check (value = "private") "hitl edit reauthorization");

  let final_calls = ref 0 in
  let failing_final_policy action =
    if action.Praxo_core.action_kind = "tool.invoke" then begin
      incr final_calls;
      if visibility action.action_arguments = "private" then
        raise (Failure "backend unavailable")
    end;
    Praxo_core.decision_make true ""
  in
  let outcome, effects, _, _ = run ~action_policy:failing_final_policy
      ~decision:(fun _ ->
        Praxo_core.interrupt_decision_make
          ~arguments:(Praxo_core.Object [
            ("text", Praxo_core.String "hello");
            ("visibility", Praxo_core.String "private")])
          Praxo_core.interrupt_edit) () in
  (match outcome with
   | Error ("POLICY_ERROR", _) -> ()
   | _ -> fail "hitl edit should classify policy backend failure");
  check (effects = 0 && !final_calls = 2)
    "hitl edit policy backend failure zero effects";

  let outcome, effects, _, _ = run ~decision:(fun _ ->
      Praxo_core.interrupt_decision_make ~reason:"denied by reviewer"
        Praxo_core.interrupt_reject) () in
  (match outcome with
   | Error ("AGENT_APPROVAL_DENIED", message) ->
       check (Praxo_core.ends_with "denied by reviewer" message) "hitl reject reason"
   | _ -> fail "hitl reject code");
  check (effects = 0) "hitl reject effects";

  let outcome, effects, _, _ = run ~echo_tool:true ~decision:(fun _ ->
      Praxo_core.interrupt_decision_make ~response:"cached"
        Praxo_core.interrupt_respond) () in
  (match outcome with
   | Ok result -> check (result.Praxo_core.result_output = "\"cached\"") "hitl respond output"
   | Error (code, _) -> fail ("hitl respond failed: " ^ code));
  check (effects = 0) "hitl respond effects";

  let outcome, effects, _, events = run () in
  (match outcome with
   | Error ("AGENT_INTERRUPT_UNHANDLED", _) -> ()
   | _ -> fail "hitl unhandled code");
  check (effects = 0) "hitl unhandled effects";
  check (not (List.mem "tool.interrupt" events)) "hitl unhandled event";

  let invalid code decision =
    let outcome, effects, _, _ = run ~decision () in
    (match outcome with
     | Error (actual, _) -> check (actual = code) ("hitl " ^ code)
     | _ -> fail ("hitl " ^ code ^ " missing"));
    check (effects = 0) ("hitl " ^ code ^ " effects")
  in
  invalid "AGENT_INTERRUPT_DECISION_INVALID" (fun _ ->
    Praxo_core.interrupt_decision_make "bogus");
  invalid "AGENT_INTERRUPT_DECISION_INVALID" (fun _ ->
    Praxo_core.interrupt_decision_make Praxo_core.interrupt_edit);

  let outcome, effects, _, _ = run ~approval:(fun _ -> false) () in
  (match outcome with
   | Error ("AGENT_APPROVAL_DENIED", _) -> ()
   | _ -> fail "hitl approval denied code");
  check (effects = 0) "hitl approval denied effects";
  let outcome, effects, _, _ = run ~approval:(fun _ -> true) () in
  (match outcome with
   | Ok result -> check (result.Praxo_core.result_output = "done") "hitl approval output"
   | Error (code, _) -> fail ("hitl approval failed: " ^ code));
  check (effects = 1) "hitl approval effects";
  print_endline "test_agent_hitl passed"

let test_tool_spec_provider () =
  let parameters = Praxo_core.Object [
    ("type", Praxo_core.String "object");
    ("required", Praxo_core.Array [Praxo_core.String "value"]);
  ] in
  let tool = Praxo_core.tool_make ~parameters ~risk:"read" "custom" "Custom"
    (fun arguments -> arguments) in
  let spec = Praxo_core.tool_spec tool in
  check (spec.Praxo_core.spec_name = "custom" &&
         spec.Praxo_core.spec_risk = "read") "tool spec provider metadata";
  check (Praxo_core.json_equal spec.Praxo_core.spec_parameters parameters)
    "tool spec provider parameters";
  let plain = Praxo_core.tool_make "plain" "Plain" (fun arguments -> arguments) in
  let plain_spec = Praxo_core.tool_spec plain in
  check (Praxo_core.json_equal plain_spec.Praxo_core.spec_parameters
    (Praxo_core.Object [("type", Praxo_core.String "object")]))
    "tool spec provider default parameters";
  check (plain_spec.Praxo_core.spec_risk = "") "tool spec provider default risk";
  let seen = ref [] in
  let model = {
    Praxo_core.generate = (fun request ->
      seen := request.Praxo_core.request_tools;
      Praxo_core.response_make
        (Praxo_core.assistant_message "done" [])
        (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let options = { (Praxo_core.agent_options model) with
                  Praxo_core.agent_tools = [tool] } in
  let result = Praxo_core.run_agent options
    (Praxo_core.session_make "s1" []) "go" in
  check (result.Praxo_core.result_output = "done") "tool spec provider run";
  (match !seen with
   | [advertised] ->
       check (advertised.Praxo_core.spec_name = "custom" &&
              advertised.Praxo_core.spec_risk = "read") "advertised spec metadata";
       check (Praxo_core.json_equal advertised.Praxo_core.spec_parameters parameters)
         "advertised spec parameters"
   | _ -> fail "advertised tool spec count");
  print_endline "test_tool_spec_provider passed"

let test_agent_safe_defaults () =
  let model = Praxo_core.static_model "ok" in
  let expect_code expected thunk =
    try ignore (thunk ()); fail "expected error"
    with Praxo_core.Core_error (code, _) ->
      check (code = expected) ("expected " ^ expected)
  in
  expect_code "AGENT_INVALID_OPTIONS" (fun () ->
    ignore (Praxo_core.run_agent
      { (Praxo_core.agent_options model) with Praxo_core.agent_require_policy = true }
      (Praxo_core.session_make "s1" []) "hello"));
  let allowed_policy = { (Praxo_core.agent_options model) with
    Praxo_core.agent_policy = Some (fun _ -> true);
    Praxo_core.agent_require_policy = true } in
  let result = Praxo_core.run_agent allowed_policy (Praxo_core.session_make "s1" []) "hello" in
  check (result.Praxo_core.result_output = "ok") "require policy accepted";
  let policy_calls = ref 0 in
  let counted_model = {
    Praxo_core.generate = (fun _ ->
      incr policy_calls;
      Praxo_core.response_make
        (Praxo_core.assistant_message "done" []) (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let failing_policy = { (Praxo_core.agent_options counted_model) with
    Praxo_core.agent_policy = Some (fun _ -> raise (Failure "backend unavailable")) } in
  expect_code "POLICY_ERROR" (fun () ->
    ignore (Praxo_core.run_agent failing_policy
      (Praxo_core.session_make "s1" []) "hello"));
  check (!policy_calls = 0) "bool policy failure zero model calls";
  let failing_action_policy = { (Praxo_core.agent_options counted_model) with
    Praxo_core.agent_action_policy = Some (fun _ -> raise (Failure "backend unavailable")) } in
  expect_code "POLICY_ERROR" (fun () ->
    ignore (Praxo_core.run_agent failing_action_policy
      (Praxo_core.session_make "s1" []) "hello"));
  check (!policy_calls = 0) "action policy failure zero model calls";
  expect_code "AGENT_INVALID_OPTIONS" (fun () ->
    ignore (Praxo_core.run_agent
      { (Praxo_core.agent_options model) with Praxo_core.agent_require_tool_scope = true }
      (Praxo_core.session_make "s1" []) "hello"));
  let scoped = { (Praxo_core.agent_options model) with
    Praxo_core.agent_allowed_tools = ["echo"];
    Praxo_core.agent_require_tool_scope = true } in
  let scoped_result = Praxo_core.run_agent scoped (Praxo_core.session_make "s1" []) "hello" in
  check (scoped_result.Praxo_core.result_output = "ok") "require tool scope accepted";
  let defaults = Praxo_core.agent_options model in
  check (not defaults.Praxo_core.agent_require_policy) "default require policy";
  check (not defaults.Praxo_core.agent_require_tool_scope) "default require tool scope";
  let default_result = Praxo_core.run_agent defaults (Praxo_core.session_make "s1" []) "hello" in
  check (default_result.Praxo_core.result_output = "ok") "defaults preserve behavior";
  print_endline "test_agent_safe_defaults passed"

let test_mcp () =
  let calls = ref [] in
  let transport method_name params =
    calls := (method_name, params) :: !calls;
    match method_name with
    | "initialize" ->
        Praxo_core.Object [
          ("protocolVersion", Praxo_core.String "2024-11-05");
          ("serverInfo", Praxo_core.Object [("name", Praxo_core.String "fake")]);
        ]
    | "tools/list" ->
        (match field "cursor" params with
         | Some (Praxo_core.String "c1") ->
             Praxo_core.Object [
               ("tools", Praxo_core.Array [
                 Praxo_core.Object [("name", Praxo_core.String "two")];
               ]);
             ]
         | _ ->
             Praxo_core.Object [
               ("tools", Praxo_core.Array [
                 Praxo_core.Object [("name", Praxo_core.String "echo")];
               ]);
               ("nextCursor", Praxo_core.String "c1");
             ])
    | "tools/call" ->
        Praxo_core.Object [
          ("content", Praxo_core.Array [
            Praxo_core.Object [
              ("type", Praxo_core.String "text");
              ("text", Praxo_core.String "ok");
            ];
          ]);
        ]
    | _ -> Praxo_core.Object []
  in
  let client = Praxo_core.mcp_client transport in
  check (client.Praxo_core.mcp_protocol_version = "2024-11-05") "mcp protocol version";
  check (List.mem_assoc "notifications/initialized" !calls) "mcp initialized notification";
  let tools = Praxo_core.mcp_list_tools client in
  check (List.length tools = 2) "mcp pagination";
  check (List.exists (fun tool ->
    match field "name" tool with
    | Some (Praxo_core.String "echo") -> true
    | _ -> false) tools) "mcp tool echo";
  let value = Praxo_core.mcp_call_tool client "echo" (Praxo_core.Object []) in
  check (match value with Praxo_core.String "ok" -> true | _ -> false) "mcp call text";
  Praxo_core.mcp_close client;
  check client.Praxo_core.mcp_closed "mcp closed";
  let closed_code =
    try ignore (Praxo_core.mcp_list_tools client); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (closed_code = "MCP_CLOSED") "mcp closed guard";

  let duplicate_transport method_name _ =
    match method_name with
    | "initialize" -> Praxo_core.Object [("protocolVersion", Praxo_core.String "2024-11-05")]
    | "tools/list" ->
        Praxo_core.Object [("tools", Praxo_core.Array [
          Praxo_core.Object [("name", Praxo_core.String "echo")];
          Praxo_core.Object [("name", Praxo_core.String "echo")];
        ])]
    | _ -> Praxo_core.Object []
  in
  let duplicate = Praxo_core.mcp_client duplicate_transport in
  let duplicate_code =
    try ignore (Praxo_core.mcp_list_tools duplicate); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (duplicate_code = "MCP_DUPLICATE_TOOL") "mcp duplicate tool";

  let cursor_transport method_name _ =
    match method_name with
    | "initialize" -> Praxo_core.Object [("protocolVersion", Praxo_core.String "2024-11-05")]
    | "tools/list" ->
        Praxo_core.Object [
          ("tools", Praxo_core.Array []);
          ("nextCursor", Praxo_core.String "c1");
        ]
    | _ -> Praxo_core.Object []
  in
  let cursor_client = Praxo_core.mcp_client cursor_transport in
  let cursor_code =
    try ignore (Praxo_core.mcp_list_tools cursor_client); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (cursor_code = "MCP_PAGINATION") "mcp repeated cursor";

  let failing_transport method_name _ =
    match method_name with
    | "initialize" -> Praxo_core.Object [("protocolVersion", Praxo_core.String "2024-11-05")]
    | "tools/call" -> Praxo_core.Object [("isError", Praxo_core.Bool true)]
    | _ -> Praxo_core.Object []
  in
  let failing = Praxo_core.mcp_client failing_transport in
  let failing_code =
    try ignore (Praxo_core.mcp_call_tool failing "echo" (Praxo_core.Object [])); ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (failing_code = "MCP_TOOL_ERROR") "mcp tool error";
  print_endline "test_mcp passed"

let test_seams () =
  let captured = ref "" in
  let transport method_name _url _content_type body =
    if method_name <> "POST" then fail "otel method";
    captured := body;
    (200, "")
  in
  let sink = Praxo_core.otel_sink_new "https://otel.example/v1/traces"
      transport (fun () -> 1794294000000000000) in
  let sink = { sink with Praxo_core.otel_allowed_data_keys = ["name"] } in
  let event = Praxo_core.event_make "tool.call" "s1" (Some "run-123")
      (Praxo_core.Object [
        ("name", Praxo_core.String "echo");
        ("secret", Praxo_core.String "hidden");
      ]) in
  Praxo_core.otel_emit sink event;
  let payload = Praxo_core.parse_json !captured in
  let resource_span = List.hd (array_field "resourceSpans" payload) in
  let scope_span = List.hd (array_field "scopeSpans" resource_span) in
  let span = List.hd (array_field "spans" scope_span) in
  check (string_field "name" span = "praxo.tool.call") "otel span name";
  check (String.length (string_field "traceId" span) = 32) "otel trace id";
  check (String.length (string_field "spanId" span) = 16) "otel span id";
  let attributes = array_field "attributes" span in
  let has_key key =
    List.exists (fun attribute ->
      match field "key" attribute with
      | Some (Praxo_core.String name) -> name = key
      | _ -> false) attributes
  in
  check (has_key "praxo.event.data.name") "otel allowed data";
  check (not (has_key "praxo.event.data.secret")) "otel excluded data";
  check (not (has_key "praxo.session.id")) "otel correlation omitted";
  check (not (has_key "praxo.run.id")) "otel run correlation omitted";

  let correlated_sink = { sink with Praxo_core.otel_include_correlation_ids = true } in
  Praxo_core.otel_emit correlated_sink event;
  let correlated_payload = Praxo_core.parse_json !captured in
  let correlated_resource = List.hd (array_field "resourceSpans" correlated_payload) in
  let correlated_scope = List.hd (array_field "scopeSpans" correlated_resource) in
  let correlated_span = List.hd (array_field "spans" correlated_scope) in
  let correlated_attributes = array_field "attributes" correlated_span in
  let has_correlated_key key =
    List.exists (fun attribute ->
      match field "key" attribute with
      | Some (Praxo_core.String name) -> name = key
      | _ -> false) correlated_attributes
  in
  check (has_correlated_key "praxo.session.id") "otel correlated session";
  check (has_correlated_key "praxo.run.id") "otel correlated run";

  let failing_sink = Praxo_core.otel_sink_new "https://otel.example"
      (fun _ _ _ _ -> (500, "boom")) (fun () -> 1) in
  let otel_error =
    try Praxo_core.otel_emit failing_sink event; ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (otel_error = "OTEL_HTTP") "otel failure code";

  let metric_captured = ref "" in
  let metric_transport method_name _url _content_type body =
    if method_name <> "POST" then fail "otel metrics method";
    metric_captured := body;
    (200, "")
  in
  let metrics = Praxo_core.otel_metrics_new "https://otel.example/v1/metrics"
      metric_transport (fun () -> 1794294000000000000) in
  Praxo_core.otel_metrics_record_failure metrics
    [("code", "AGENT_MAX_STEPS"); ("category", "resource");
     ("operation", "run.execute")];
  let metric_payload = Praxo_core.parse_json !metric_captured in
  let resource_metric = List.hd (array_field "resourceMetrics" metric_payload) in
  let scope_metric = List.hd (array_field "scopeMetrics" resource_metric) in
  let metric = List.hd (array_field "metrics" scope_metric) in
  check (string_field "name" metric = "praxo.execution.failures")
    "otel metric name";
  let sum = match field "sum" metric with
    | Some value -> value
    | None -> fail "missing metric sum" in
  let point = List.hd (array_field "dataPoints" sum) in
  let metric_attributes = array_field "attributes" point in
  let find_attribute key =
    List.find_map (fun attribute ->
      match field "key" attribute with
      | Some (Praxo_core.String name) when name = key ->
          (match field "value" attribute with
           | Some value -> field "stringValue" value
           | None -> None)
      | _ -> None) metric_attributes
  in
  check (find_attribute "code" = Some (Praxo_core.String "AGENT_MAX_STEPS"))
    "otel metric code";
  check (find_attribute "category" = Some (Praxo_core.String "resource"))
    "otel metric category";
  check (find_attribute "operation" = Some (Praxo_core.String "run.execute"))
    "otel metric operation";

  let rejecting_transport _ _ _ _ = fail "metric transport must not be called" in
  let rejecting_metrics = Praxo_core.otel_metrics_new
      "https://otel.example/v1/metrics" rejecting_transport (fun () -> 1) in
  let rejected_metric = try
      Praxo_core.otel_metrics_record_failure rejecting_metrics
        [("code", "AGENT_MAX_STEPS"); ("category", "resource");
         ("operation", "run.execute"); ("run_id", "run-123")];
      false
    with Invalid_argument _ -> true
  in
  check rejected_metric "otel metric rejects unbounded labels";

  let failing_metrics = Praxo_core.otel_metrics_new
      "https://otel.example/v1/metrics"
      (fun _ _ _ _ -> (503, "down")) (fun () -> 1) in
  let failing_metric_code =
    try
      Praxo_core.otel_metrics_record_failure failing_metrics
        [("code", "AGENT_MAX_STEPS"); ("category", "resource");
         ("operation", "run.execute")];
      ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (failing_metric_code = "OTEL_HTTP") "otel metric error code";

  let documents = Praxo_core.retrieve_documents
      (fun query limit -> [{
         Praxo_core.document_id = "doc-1";
         document_content = query ^ ":" ^ string_of_int limit;
         document_metadata = [("source", "fixture")];
         document_score = 0.5;
       }]) "hello" 3
  in
  check (List.length documents = 1) "retriever count";
  check ((List.hd documents).Praxo_core.document_content = "hello:3")
    "retriever query";

  let request = {
    Praxo_core.request_parent_session_id = "parent";
    request_agent_id = "child";
    request_prompt = "look up";
    request_mode = "fork";
  } in
  let task = Praxo_core.subagent_run (fun _ -> {
      Praxo_core.result_task_id = "task-1";
      result_agent_id = "child";
      result_output = "done";
    }) request
  in
  check (task.Praxo_core.task_status = "completed") "delegate completed";
  check (task.Praxo_core.task_output = "done") "delegate output";
  check (task.Praxo_core.task_mode = "fork") "delegate mode";

  let failed = Praxo_core.subagent_run
      (fun _ -> raise (Praxo_core.Core_error ("BOOM", "boom"))) request
  in
  check (failed.Praxo_core.task_status = "failed") "delegate failure status";
  check (failed.Praxo_core.task_error = "BOOM") "delegate failure code";

  let failed_generic = Praxo_core.subagent_run
      (fun _ -> failwith "runner exploded") request
  in
  check (failed_generic.Praxo_core.task_status = "failed") "delegate generic failure status";
  check (Praxo_core.starts_with "Failure(\"runner exploded\")"
    failed_generic.Praxo_core.task_error) "delegate generic failure error";

  let invalid = { request with request_agent_id = "" } in
  let invalid_code =
    try
      ignore (Praxo_core.subagent_run (fun _ -> {
        Praxo_core.result_task_id = "";
        result_agent_id = "";
        result_output = "";
      }) invalid);
      ""
    with Praxo_core.Core_error (code, _) -> code
  in
  check (invalid_code = "SUBAGENT_INVALID") "delegate invalid";
  print_endline "test_seams passed"

let test_candidate () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "candidate" [] in
  let response text = response_make (assistant_message text []) (usage_make 0 0) in
  let static = static_model "done" in
  let model_calls = ref 0 in
  let counting text = {
    generate = (fun _ -> incr model_calls; response text);
    generate_stream = None;
  } in
  let ask name = {
    generate = (fun _ ->
      response_make (assistant_message "" [tool_invocation_make "call-1" name Null])
        (usage_make 0 0));
    generate_stream = None;
  } in
  let expect code thunk =
    try
      ignore (thunk ());
      fail ("expected " ^ code)
    with Execution_failure failure ->
      check (failure.failure_code = code)
        ("expected " ^ code ^ ", got " ^ failure.failure_code);
      failure
  in

  let raw = options (counting "done") in
  let guarded = { raw with
    base = { raw.base with agent_events = Some (fun _ ->
      raise (Failure "event before validation")) } } in
  let failure = expect "AGENT_POLICY_REQUIRED" (fun () -> run guarded session "go") in
  check (failure.failure_operation = "run.validate") "missing policy operation";
  check (!model_calls = 0) "missing policy must not call model";
  let missing_scope = { guarded with allow_no_policy = true } in
  let failure = expect "AGENT_TOOL_SCOPE_REQUIRED" (fun () -> run missing_scope session "go") in
  check (failure.failure_operation = "run.validate") "missing scope operation";
  let missing_policy = { raw with allow_all_tools = true } in
  ignore (expect "AGENT_POLICY_REQUIRED" (fun () -> run missing_policy session "go"));
  let permissive = { raw with
    allow_no_policy = true;
    allow_all_tools = true;
    base = { raw.base with agent_events = None } } in
  check ((run permissive session "go").result_output = "done") "independent opt-outs";
  let forced_policy = { permissive with
    base = { permissive.base with agent_require_policy = true } } in
  let policy_calls = !model_calls in
  ignore (expect "AGENT_POLICY_REQUIRED" (fun () -> run forced_policy session "go"));
  check (!model_calls = policy_calls) "require policy blocks model";
  let forced_scope = { permissive with
    base = { permissive.base with agent_require_tool_scope = true } } in
  let scope_calls = !model_calls in
  ignore (expect "AGENT_TOOL_SCOPE_REQUIRED" (fun () -> run forced_scope session "go"));
  check (!model_calls = scope_calls) "require tool scope blocks model";
  let conflict = { permissive with scope = Some [] } in
  ignore (expect "AGENT_INVALID_OPTIONS" (fun () -> run conflict session "go"));
  let empty_name = { permissive with scope = Some [""] } in
  ignore (expect "AGENT_INVALID_OPTIONS" (fun () -> run empty_name session "go"));

  let tool_calls = ref 0 in
  let echo = tool_make "echo" "" (fun _ -> incr tool_calls; String "ok") in
  let empty_scope = options (ask "echo") in
  let empty_scope = { empty_scope with
    base = { empty_scope.base with
      agent_tools = [echo];
      agent_policy = Some (fun _ -> true) };
    scope = Some [] } in
  let failure = expect "AGENT_TOOL_NOT_ALLOWED" (fun () -> run empty_scope session "go") in
  check (failure.failure_operation = "tool.authorize") "empty scope authorization";
  check (!tool_calls = 0) "empty scope invokes no tools";
  let seen_specs = ref [] in
  let inspect = {
    generate = (fun request ->
      seen_specs := List.map (fun spec -> spec.spec_name) request.request_tools;
      response "done");
    generate_stream = None;
  } in
  let empty_scope = { empty_scope with
    base = { empty_scope.base with
      agent_model = inspect;
      agent_require_tool_scope = true } } in
  check ((run empty_scope session "go").result_output = "done")
    "empty scope valid with legacy require flag";
  check (!seen_specs = []) "empty scope advertises zero tools";

  let late_calls = ref 0 in
  let late = tool_make "late" "" (fun _ -> incr late_calls; String "late") in
  let registry = ref [echo] in
  let advertised = ref [] in
  let late_model = {
    generate = (fun request ->
      advertised := List.map (fun spec -> spec.spec_name) request.request_tools;
      response_make (assistant_message "" [tool_invocation_make "c1" "late" Null])
        (usage_make 0 0));
    generate_stream = None;
  } in
  let assembled = options late_model in
  let assembled = { assembled with
    base = { assembled.base with
      agent_tools = !registry;
      agent_policy = Some (fun _ -> true) } } in
  let assembled = all_registered_tools assembled in
  check (assembled.scope = Some ["echo"]) "assembly snapshots registered names";
  registry := !registry @ [late];
  ignore (expect "AGENT_TOOL_NOT_ALLOWED" (fun () -> run assembled session "go"));
  check (!advertised = ["echo"]) "late registration is not advertised";
  check (!late_calls = 0) "late registration is not permitted";

  let limit = call_limit 4 4 in
  let revalidated = options static in
  let revalidated = { revalidated with
    base = { revalidated.base with
      agent_policy = Some (fun _ -> true);
      agent_call_limit = Some limit };
    scope = Some [] } in
  check ((run revalidated session "go").result_output = "done") "valid entry runs";
  check (limit.models_called = 0 && limit.tools_called = 0)
    "effective call limit is copied at entry";
  let invalid = { revalidated with
    base = { revalidated.base with agent_policy = None } } in
  ignore (expect "AGENT_POLICY_REQUIRED" (fun () -> run invalid session "go"));

  let native = Failure "credential=do-not-export" in
  let failing = { generate = (fun _ -> raise native); generate_stream = None } in
  let model_failure = { (options failing) with allow_no_policy = true; scope = Some [] } in
  let failure = expect "AGENT_MODEL_FAILED" (fun () -> run model_failure session "go") in
  check (failure.failure_operation = "model.generate") "model operation";
  check (failure.failure_category = "model") "model category";
  check (failure.failure_cause == native) "native cause retained";
  let different = {
    generate = (fun _ -> raise (Failure "another message"));
    generate_stream = None;
  } in
  let model_different = { model_failure with
    base = { model_failure.base with agent_model = different } } in
  ignore (expect "AGENT_MODEL_FAILED" (fun () -> run model_different session "go"));
  let spoof = {
    generate = (fun _ -> raise (Failure "AGENT_CANCELLED"));
    generate_stream = None;
  } in
  let model_spoof = { model_failure with
    base = { model_failure.base with agent_model = spoof } } in
  ignore (expect "AGENT_MODEL_FAILED" (fun () -> run model_spoof session "go"));
  let trusted = Core_error ("AGENT_POLICY_DENIED", "trusted") in
  let trusted_model = {
    generate = (fun _ -> raise trusted);
    generate_stream = None;
  } in
  let model_trusted = { model_failure with
    base = { model_failure.base with agent_model = trusted_model } } in
  let failure = expect "AGENT_POLICY_DENIED" (fun () -> run model_trusted session "go") in
  check (failure.failure_operation = "policy.authorize") "trusted identity operation";

  let policy_failure = options static in
  let policy_failure = { policy_failure with
    base = { policy_failure.base with
      agent_policy = Some (fun _ -> raise native) };
    scope = Some [] } in
  let failure = expect "AGENT_POLICY_FAILED" (fun () -> run policy_failure session "go") in
  check (failure.failure_operation = "policy.authorize") "policy failure operation";
  check (failure.failure_cause == native) "policy failure cause";
  let policy_denial = options static in
  let policy_denial = { policy_denial with
    base = { policy_denial.base with agent_policy = Some (fun _ -> false) };
    allow_all_tools = true } in
  let failure = expect "AGENT_POLICY_DENIED" (fun () -> run policy_denial session "go") in
  check (failure.failure_operation = "policy.authorize") "policy denial operation";

  let selector = options (ask "echo") in
  let selector = { selector with
    base = { selector.base with
      agent_tools = [echo];
      agent_tool_selection = Some [] };
    allow_no_policy = true;
    allow_all_tools = true } in
  let before = !tool_calls in
  let failure = expect "AGENT_TOOL_NOT_SELECTED" (fun () -> run selector session "go") in
  check (failure.failure_operation = "tool.authorize") "all-tools opt-out retains selector";
  check (!tool_calls = before) "selector rejection has no effect";

  let two_calls = {
    generate = (fun _ ->
      response_make (assistant_message "" [
        tool_invocation_make "c1" "echo" Null;
        tool_invocation_make "c2" "echo" Null]) (usage_make 0 0));
    generate_stream = None;
  } in
  let limited = options two_calls in
  let limited = { limited with
    base = { limited.base with
      agent_tools = [echo];
      agent_call_limit = Some (call_limit 4 1) };
    allow_no_policy = true;
    allow_all_tools = true } in
  let before = !tool_calls in
  let failure = expect "AGENT_TOOL_CALL_LIMIT" (fun () -> run limited session "go") in
  check (failure.failure_operation = "tool.invoke") "all-tools opt-out retains tool limit";
  check (!tool_calls = before) "tool limit rejects before effect";

  let boom = tool_make "boom" "" (fun _ -> raise native) in
  let tool_model = scripted_model [
    response_make (assistant_message "" [tool_invocation_make "c1" "boom" Null])
      (usage_make 0 0) ] in
  let tool_run = options tool_model in
  let tool_run = { tool_run with
    base = { tool_run.base with
      agent_tools = [boom];
      agent_policy = Some (fun _ -> true) };
    scope = Some ["boom"] } in
  let failure = expect "TOOL_INVOCATION_FAILED" (fun () -> run tool_run session "go") in
  check (failure.failure_operation = "tool.invoke") "tool operation";
  check (failure.failure_cause == native) "tool cause";

  let unsupported = options static in
  let unsupported = { unsupported with allow_no_policy = true; scope = Some [] } in
  let failure = expect "MODEL_OPERATION_UNSUPPORTED" (fun () ->
    run_stream unsupported session "go" (fun _ -> ())) in
  check (failure.failure_operation = "model.stream") "unsupported stream operation";
  let streaming = {
    generate = (fun _ -> response "streamed");
    generate_stream = Some (fun _ deliver -> deliver "delta"; response "streamed");
  } in
  let stream_ok = { (options streaming) with allow_no_policy = true; scope = Some [] } in
  let deltas = ref [] in
  check ((run_stream stream_ok session "go" (fun delta ->
    deltas := !deltas @ [delta])).result_output = "streamed") "stream output";
  check (!deltas = ["delta"]) "stream delta delivered";
  let failure = expect "STREAM_DELIVERY_FAILED" (fun () ->
    run_stream stream_ok session "go" (fun _ -> raise native)) in
  check (failure.failure_operation = "stream.deliver") "delivery operation";
  check (failure.failure_cause == native) "delivery cause";
  let provider_fail = {
    generate = (fun _ -> response "x");
    generate_stream = Some (fun _ _ -> raise native);
  } in
  let provider = { stream_ok with
    base = { stream_ok.base with agent_model = provider_fail } } in
  let failure = expect "AGENT_MODEL_FAILED" (fun () ->
    run_stream provider session "go" (fun _ -> ())) in
  check (failure.failure_operation = "model.stream") "provider stream operation";

  let events = ref [] in
  let reporting_model = {
    generate = (fun _ -> raise native);
    generate_stream = None;
  } in
  let reported = options reporting_model in
  let reported = { reported with
    base = { reported.base with agent_events = Some (fun event ->
      events := event :: !events) };
    allow_no_policy = true;
    scope = Some [] } in
  ignore (expect "AGENT_MODEL_FAILED" (fun () -> run reported session "go"));
  let failed_event = List.hd !events in
  check (failed_event.event_type = "run.failed") "failed event delivered";
  check (failed_event.event_data =
    Object [
      ("code", String "AGENT_MODEL_FAILED");
      ("category", String "model");
      ("operation", String "model.generate");
    ]) "failed event uses allowlisted projection";
  let reporting_failure = { reported with
    base = { reported.base with agent_events = Some (fun event ->
      if event.event_type = "run.failed" then raise (Failure "report-secret")) } } in
  let failure = expect "AGENT_MODEL_FAILED" (fun () ->
    run reporting_failure session "go") in
  check (failure.failure_cause == native) "report failure cannot replace primary";

  let completion_types = ref [] in
  let completion = options static in
  let completion = { completion with
    base = { completion.base with agent_events = Some (fun event ->
      completion_types := !completion_types @ [event.event_type];
      if event.event_type = "run.completed" then raise native) };
    allow_no_policy = true;
    scope = Some [] } in
  let failure = expect "SINK_DELIVERY_FAILED" (fun () -> run completion session "go") in
  check (failure.failure_operation = "sink.emit") "completion sink operation";
  check (!completion_types = ["run.started"; "run.completed"])
    "completion delivery does not emit an opposite terminal event";

  let tool_result = Boundary.project (Boundary.at "tool.result" (Failure "serialize")) in
  check (tool_result.failure_code = "TOOL_RESULT") "tool result classification";
  check (tool_result.failure_operation = "tool.result") "tool result operation";

  let legacy = { (agent_options static) with agent_tools = [echo] } in
  check ((run_agent legacy session "legacy").result_output = "done")
    "legacy permissive default unchanged";
  check (spec_version = "0.4.0") "released contract version";
  check (target_spec_version = "0.3.0") "candidate target contract";
  check (released_spec_version = "0.4.0") "released contract binding";
  check (candidate_version = "0.24.0") "candidate metadata version";
  print_endline "test_candidate passed"

let test_gov_04_retained_configuration () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "gov04-retained" [] in
  let expect code thunk =
    try
      ignore (thunk ());
      fail ("expected " ^ code)
    with Execution_failure failure ->
      check (failure.failure_code = code)
        ("expected " ^ code ^ ", got " ^ failure.failure_code)
  in
  let called = ref [] in
  let echo = tool_make "echo" "" (fun _ -> called := !called @ ["echo"]; String "echo") in
  let later = tool_make "later" "" (fun _ -> called := !called @ ["later"]; String "later") in
  let ask_once name =
    let step = ref 0 in
    {
      generate = (fun _ ->
        incr step;
        if !step = 1 then
          response_make
            (assistant_message "" [tool_invocation_make "call-1" name Null])
            (usage_make 0 0)
        else
          response_make (assistant_message "done" []) (usage_make 0 0));
      generate_stream = None;
    }
  in
  let deny_tool kind = kind <> "tool.invoke" in
  let policy_source = ref { (agent_options (ask_once "echo")) with
    agent_tools = [echo];
    agent_policy = Some deny_tool } in
  let policy_candidate = { (options (!policy_source).agent_model) with
    base = !policy_source;
    scope = Some ["echo"] } in
  policy_source := { !policy_source with agent_policy = None };
  ignore (expect "AGENT_POLICY_DENIED" (fun () -> run policy_candidate session "go"));
  check (!called = []) "retained policy blocks tool effects";
  let rebuilt_without_policy = { policy_candidate with base = !policy_source } in
  ignore (expect "AGENT_POLICY_REQUIRED" (fun () -> run rebuilt_without_policy session "go"));

  called := [];
  let scope_source = ref { (agent_options (ask_once "later")) with
    agent_tools = [echo];
    agent_policy = Some (fun _ -> true) } in
  let scope_candidate = { (options (!scope_source).agent_model) with
    base = !scope_source;
    scope = Some ["echo"] } in
  scope_source := { !scope_source with agent_tools = [echo; later] };
  ignore (expect "AGENT_TOOL_NOT_ALLOWED" (fun () -> run scope_candidate session "go"));
  check (!called = []) "retained scope blocks late tool";

  let rebuilt_widened = { scope_candidate with
    base = { !scope_source with agent_model = ask_once "later" };
    scope = Some ["echo"; "later"] } in
  let result = run rebuilt_widened session "go" in
  check (result.result_output = "done") "explicit rebuild runs widened scope";
  check (!called = ["later"]) "explicit rebuild invokes widened tool";
  print_endline "test_gov_04_retained_configuration passed"

let test_exec_01_effective_call_history () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec01" [] in
  let run_case mode =
    let executed_echo = ref 0 in
    let executed_replacement = ref 0 in
    let executed_untouched = ref 0 in
    let tools = [
      tool_make "echo" "Echo" (fun _ -> incr executed_echo; String "echo-result");
      tool_make "replacement" "Replacement" (fun _ ->
        incr executed_replacement; String "replacement-result");
      tool_make "untouched" "Untouched" (fun _ ->
        incr executed_untouched; String "untouched-result");
    ] in
    let first =
      if mode = "hitl" then
        tool_invocation_make "edit-id" "echo"
          (Object [("value", String "original")])
      else
        tool_invocation_make "original-id" "echo"
          (Object [("value", Object [("text", String "original")])])
    in
    let proposal = assistant_message "tool proposal" [
      first;
      tool_invocation_make "untouched-id" "untouched"
        (Object [("value", String "untouched")]);
    ] in
    let proposal_response = response_make proposal (usage_make 0 0) in
    let captured = ref None in
    let step = ref 0 in
    let model = {
      generate = (fun request ->
        incr step;
        if !step = 1 then proposal_response
        else begin
          captured := Some request.request_messages;
          response_make (assistant_message "final" []) (usage_make 0 0)
        end);
      generate_stream = None;
    } in
    let base = { (agent_options model) with
      agent_tools = tools;
      agent_policy = Some (fun _ -> true) } in
    let candidate =
      if mode = "middleware" then
        let rewrite call =
          if call.invocation_id = "original-id" then {
            invocation_id = "replacement-id";
            invocation_name = "replacement";
            invocation_arguments =
              Object [("value", Object [("text", String "edited")])];
          } else call
        in
        { (options model) with
          base;
          scope = Some ["echo"; "replacement"; "untouched"];
          tool_middleware = [rewrite] }
      else
        { (options model) with
          base = { base with
            agent_interrupt_on = ["echo"];
            agent_on_interrupt_decision = Some (fun _ ->
              interrupt_decision_make
                ~arguments:(Object [
                  ("value", Object [("text", String "edited")])])
                interrupt_edit) };
          scope = Some ["echo"; "untouched"] }
    in
    let result = run candidate session "go" in
    check (result.result_output = "final") (mode ^ " output");
    check (!step = 2) (mode ^ " steps");
    check (!executed_untouched = 1) (mode ^ " untouched executed");
    (match proposal.message_calls with
     | first_call :: _ ->
         check (first_call.invocation_id =
                (if mode = "hitl" then "edit-id" else "original-id"))
           (mode ^ " proposal id");
         check (first_call.invocation_name = "echo") (mode ^ " proposal name")
     | [] -> check false (mode ^ " proposal calls"));
    let messages =
      match !captured with Some value -> value | None -> fail "captured messages" in
    let assistant =
      match List.find_opt (fun message ->
        message.message_role = "assistant" && message.message_calls <> [])
          messages with
      | Some message -> message
      | None -> fail "assistant call history" in
    let effective = List.hd assistant.message_calls in
    let untouched = List.nth assistant.message_calls 1 in
    let tool_result id =
      List.find_opt (fun message ->
        message.message_role = "tool" && message.message_tool_id = Some id)
        messages in
    let result_payload id =
      match tool_result id with
      | Some message -> message.message_content
      | None -> fail ("missing tool result " ^ id) in
    if mode = "middleware" then begin
      check (effective.invocation_id = "replacement-id") "middleware effective id";
      check (effective.invocation_name = "replacement") "middleware effective name";
      check (json_equal effective.invocation_arguments
               (Object [("value", Object [("text", String "edited")])]))
        "middleware effective arguments";
      check (!executed_replacement = 1) "middleware replacement executed";
      check (!executed_echo = 0) "middleware original not executed";
      check (json_equal
               (parse_json (result_payload "replacement-id"))
               (String "replacement-result")) "middleware result id"
    end else begin
      check (effective.invocation_id = "edit-id") "hitl effective id";
      check (effective.invocation_name = "echo") "hitl effective name";
      check (json_equal effective.invocation_arguments
               (Object [("value", Object [("text", String "edited")])]))
        "hitl effective arguments";
      check (!executed_echo = 1) "hitl echo executed";
      check (!executed_replacement = 0) "hitl replacement not executed";
      check (json_equal
               (parse_json (result_payload "edit-id"))
               (String "echo-result")) "hitl result id"
    end;
    check (effective.invocation_id <> "original-id") "stale original id removed";
    check (untouched.invocation_id = "untouched-id") "untouched id";
    check (untouched.invocation_name = "untouched") "untouched name";
    check (json_equal
             (parse_json (result_payload "untouched-id"))
             (String "untouched-result")) "untouched result id"
  in
  run_case "middleware";
  run_case "hitl";
  print_endline "test_exec_01_effective_call_history passed"

let test_exec_02_model_middleware_order () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec02" [] in
  let run_case stream =
    let order = ref [] in
    let wrap name next = {
      generate = (fun request ->
        order := !order @ [name];
        next.generate request);
      generate_stream = (match next.generate_stream with
        | None -> None
        | Some stream -> Some (fun request deliver ->
            order := !order @ [name];
            stream request deliver));
    } in
    let base =
      if stream then {
        generate = (fun _ -> fail "non-stream model must not run");
        generate_stream = Some (fun _ deliver ->
          deliver "delta";
          response_make (assistant_message "streamed" []) (usage_make 0 0));
      } else {
        generate = (fun _ ->
          response_make (assistant_message "plain" []) (usage_make 0 0));
        generate_stream = None;
      } in
    let candidate = { (options base) with
      scope = Some [];
      allow_no_policy = true;
      model_middleware = [wrap "outer"; wrap "inner"] } in
    if stream then begin
      let deltas = ref [] in
      let result =
        run_stream candidate session "go" (fun delta ->
          deltas := !deltas @ [delta]) in
      check (result.result_output = "streamed") "stream output";
      check (!deltas = ["delta"]) "stream delta"
    end else
      check ((run candidate session "go").result_output = "plain") "plain output";
    check (!order = ["outer"; "inner"])
      ("middleware order " ^ String.concat "," !order)
  in
  run_case false;
  run_case true;
  print_endline "test_exec_02_model_middleware_order passed"

let test_exec_03_batch_outcome_observation () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec03" [] in
  let primary = Failure "first tool failure" in
  let fail_calls = ref 0 in
  let ok_calls = ref 0 in
  let tools = [
    tool_make "fail" "Fail" (fun _ -> incr fail_calls; raise primary);
    tool_make "ok" "Ok" (fun _ -> incr ok_calls; String "ok-result");
  ] in
  let step = ref 0 in
  let model = {
    generate = (fun _ ->
      incr step;
      if !step = 1 then
        response_make (assistant_message "" [
          tool_invocation_make "one" "fail" Null;
          tool_invocation_make "two" "ok" Null;
        ]) (usage_make 0 0)
      else response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let observed = ref [] in
  let candidate = { (options model) with
    base = { (agent_options model) with
      agent_tools = tools;
      agent_policy = Some (fun _ -> true) };
    scope = Some ["fail"; "ok"];
    on_tool_result = Some (fun call value error ->
      observed := !observed @ [(call.invocation_name, value, error)]) } in
  let failure =
    try ignore (run candidate session "go"); fail "expected batch failure"
    with Execution_failure failure -> failure in
  check (failure.failure_code = "TOOL_INVOCATION_FAILED") "batch primary code";
  check (failure.failure_operation = "tool.invoke") "batch primary operation";
  (match failure.failure_cause with
   | Failure message -> check (message = "first tool failure")
       "batch primary cause"
   | _ -> check false "batch primary cause");
  check (!fail_calls = 1) "fail invoked once";
  check (!ok_calls = 1) "later outcome invoked after failure";
  check (List.length !observed = 2) "all batch outcomes observed";
  (match !observed with
   | [(first_name, _, first_error); (second_name, second_value, second_error)] ->
       check (first_name = "fail") "observed first name";
       (match first_error with
        | Some (Execution_failure classified) ->
            check (classified.failure_code = "TOOL_INVOCATION_FAILED")
              "observed first code"
        | Some _ -> check false "observed first classification"
        | None -> check false "observed first error");
       check (second_name = "ok") "observed second name";
       check (json_equal second_value (String "ok-result"))
         "observed second value";
       check (second_error = None) "observed second no error"
   | _ -> check false "observed batch shape");
  print_endline "test_exec_03_batch_outcome_observation passed"

let test_exec_04_cancellation_commit_ordering () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec04" [] in
  let cancelled = ref false in
  let events = ref [] in
  let trace = ref [] in
  let projections = ref [] in
  let model = {
    generate = (fun _ ->
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with
      agent_events = Some (fun event ->
        events := !events @ [event.event_type];
        trace := !trace @ ["event:" ^ event.event_type]);
      agent_on_stream = Some (fun part ->
        if part.part_kind = "values" &&
           field "status" part.part_data = Some (String "cancelled") then begin
          projections := !projections @ [(part.part_step, part.part_data)];
          trace := !trace @ ["stream:cancelled"]
        end) };
    cancellation = Some (fun () -> !cancelled);
    cleanups = [(fun _ _ -> cancelled := true)] } in
  let failure =
    try ignore (run candidate session "go"); fail "expected cancellation"
    with Execution_failure failure -> failure in
  check (failure.failure_code = "AGENT_CANCELLED") "cancellation code";
  check (failure.failure_operation = "run.execute") "cancellation operation";
  check (!events = ["run.started"; "run.failed"]) "cancellation terminal order";
  check (List.length (List.filter (fun event ->
    event = "run.completed" || event = "run.failed") !events) = 1)
    "cancellation one terminal";
  (match !projections with
   | [(step, data)] ->
       check (step = 0) "cancellation projection step";
       check (json_equal data (Object [
         ("status", String "cancelled");
         ("reason", String "AGENT_CANCELLED")]))
         "cancellation projection data"
   | _ -> check false "cancellation projection count");
  check (!trace = ["event:run.started"; "stream:cancelled";
                   "event:run.failed"])
    "cancellation projection ordering";

  let throwing_events = ref [] in
  let projection_calls = ref 0 in
  let throwing_candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with
      agent_events = Some (fun event ->
        throwing_events := !throwing_events @ [event.event_type]);
      agent_on_stream = Some (fun part ->
        if part.part_kind = "values" &&
           field "status" part.part_data = Some (String "cancelled") then begin
          incr projection_calls;
          raise (Failure "stream failed")
        end) };
    cancellation = Some (fun () -> true) } in
  let throwing_failure =
    try ignore (run throwing_candidate session "go");
      fail "expected cancellation"
    with Execution_failure failure -> failure in
  check (throwing_failure.failure_code = "AGENT_CANCELLED")
    "stream failure preserves cancellation";
  check (throwing_failure.failure_operation = "run.execute")
    "stream failure preserves cancellation operation";
  check (!projection_calls = 1) "stream failure projection invoked once";
  check (!throwing_events = ["run.started"; "run.failed"])
    "stream failure still emits run.failed";

  let legacy_events = ref [] in
  let legacy_parts = ref [] in
  let legacy_model = {
    generate = (fun _ -> raise_core "AGENT_CANCELLED" "cancelled");
    generate_stream = None;
  } in
  let legacy_options = { (agent_options legacy_model) with
    agent_events = Some (fun event ->
      legacy_events := !legacy_events @ [event.event_type]);
    agent_on_stream = Some (fun part ->
      if part.part_kind = "values" &&
         field "status" part.part_data = Some (String "cancelled") then
        legacy_parts := !legacy_parts @ [part]) } in
  (try ignore (run_agent legacy_options session "go");
     fail "expected legacy cancellation"
   with Core_error ("AGENT_CANCELLED", _) -> ());
  check (List.length !legacy_parts = 1) "legacy cancellation projection once";
  check (!legacy_events = ["run.started"; "run.failed"])
    "legacy cancellation failed event";

  let committed = ref false in
  let committed_events = ref [] in
  let committed_model = {
    generate = (fun _ ->
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let committed_candidate = { (options committed_model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options committed_model) with
      agent_events = Some (fun event ->
        committed_events := !committed_events @ [event.event_type];
        if event.event_type = "run.completed" then committed := true) };
    cancellation = Some (fun () -> !committed) } in
  let result = run committed_candidate session "go" in
  check (result.result_output = "done") "committed output";
  check (!committed_events = ["run.started"; "run.completed"])
    "committed terminal order";
  check (List.length (List.filter (fun event ->
    event = "run.completed" || event = "run.failed") !committed_events) = 1)
    "committed one terminal";
  print_endline "test_exec_04_cancellation_commit_ordering passed"

let test_exec_05_primary_error_precedence () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec05" [] in
  let primary = Failure "primary tool failure" in
  let tools = [tool_make "boom" "Boom" (fun _ -> raise primary)] in
  let step = ref 0 in
  let model = {
    generate = (fun _ ->
      incr step;
      if !step = 1 then
        response_make (assistant_message "" [
          tool_invocation_make "b1" "boom" Null;
        ]) (usage_make 0 0)
      else response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let events = ref [] in
  let candidate = { (options model) with
    base = { (agent_options model) with
      agent_tools = tools;
      agent_policy = Some (fun _ -> true);
      agent_events = Some (fun event ->
        events := !events @ [event.event_type];
        if event.event_type = "run.failed" then
          raise (Failure "reporting failure")) };
    scope = Some ["boom"];
    cleanups = [(fun _ _ -> raise (Failure "cleanup failure"))] } in
  let failure =
    try ignore (run candidate session "go"); fail "expected primary failure"
    with Execution_failure failure -> failure in
  check (failure.failure_code = "TOOL_INVOCATION_FAILED")
    "primary survives cleanup and reporting";
  check (failure.failure_operation = "tool.invoke") "primary operation";
  (match failure.failure_cause with
   | Failure message -> check (message = "primary tool failure")
       "primary cause"
   | _ -> check false "primary cause");
  let run_events = List.filter (fun event ->
    String.length event >= 4 && String.sub event 0 4 = "run.") !events in
  check (run_events = ["run.started"; "run.failed"]) "primary report order";
  print_endline "test_exec_05_primary_error_precedence passed"

let test_exec_06_completion_delivery_failure () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "exec06" [] in
  let model = {
    generate = (fun _ ->
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let events = ref [] in
  let probe_calls = ref 0 in
  let probe_result = ref false in
  let probe_error = ref false in
  let candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with
      agent_events = Some (fun event ->
        events := !events @ [event.event_type];
        if event.event_type = "run.completed" then
          raise (Failure "sink down")) };
    cleanups = [(fun result error ->
      incr probe_calls;
      probe_result := result <> None;
      probe_error := error <> None)] } in
  let failure =
    try ignore (run candidate session "go"); fail "expected sink failure"
    with Execution_failure failure -> failure in
  check (failure.failure_code = "SINK_DELIVERY_FAILED")
    "completion sink code";
  check (failure.failure_operation = "sink.emit")
    "completion sink operation";
  check (!events = ["run.started"; "run.completed"])
    "no opposite terminal event";
  check (List.length (List.filter (fun event ->
    event = "run.completed" || event = "run.failed") !events) = 1)
    "completion one terminal";
  check (!probe_calls = 1) "cleanup observed once";
  check !probe_result "cleanup saw committed result";
  check (not !probe_error) "cleanup saw no error";
  print_endline "test_exec_06_completion_delivery_failure passed"

let test_err_03_effect_certainty () =
  let open Praxo_candidate in
  check (effect_certainties = ["committed"; "no-effect"; "unknown"])
    "effect certainty set";
  let unknown = outcome "failed" "AGENT_CANCELLED" in
  check (unknown.outcome_state = "failed") "unknown state";
  check (unknown.outcome_reason = "AGENT_CANCELLED") "unknown reason";
  check (unknown.outcome_certainty = Unknown) "cancellation certainty unknown";
  check (effect_certainty_name unknown.outcome_certainty = "unknown")
    "unknown name";
  check (not unknown.outcome_retry) "cancellation never authorizes retry";
  let deadline = outcome "failed" "AGENT_DEADLINE_EXCEEDED" in
  check (deadline.outcome_certainty = Unknown) "deadline certainty unknown";
  check (not deadline.outcome_retry) "deadline never authorizes retry";
  let timeout = outcome "failed" "AGENT_MODEL_FAILED" in
  check (timeout.outcome_certainty = Unknown) "generic timeout unknown";
  check (not timeout.outcome_retry) "generic timeout no retry";
  let committed = outcome ~effect_verified:true "failed" "TOOL_RESULT" in
  check (committed.outcome_certainty = Committed) "verified committed";
  check (not committed.outcome_retry) "committed does not imply retry";
  let no_effect =
    outcome ~pre_effect_verified:true "failed" "TOOL_ARGUMENTS_INVALID" in
  check (no_effect.outcome_certainty = No_effect) "verified no-effect";
  check (not no_effect.outcome_retry) "no-effect does not imply retry";
  let retry =
    outcome ~effect_verified:true ~retry_safe:true "failed" "TOOL_RESULT" in
  check (retry.outcome_certainty = Committed) "retry committed";
  check retry.outcome_retry "explicit retry safety authorizes retry";
  let unsafe = outcome ~retry_safe:true "failed" "TOOL_RESULT" in
  check (unsafe.outcome_certainty = Unknown) "unsafe certainty unknown";
  check (not unsafe.outcome_retry) "unknown certainty blocks retry";
  let rejected thunk =
    try ignore (thunk ()); false with Invalid_argument _ -> true in
  check (rejected (fun () ->
    effects ~effect_verified:true ~pre_effect_verified:true ()))
    "contradictory evidence rejected";
  check (rejected (fun () ->
    execution_outcome "failed" "X" Unknown ~retry_authorized:true ()))
    "unknown retry rejected";
  check (rejected (fun () ->
    execution_outcome "bogus" "X" Unknown ())) "invalid state rejected";
  check (rejected (fun () ->
    execution_outcome "failed" "" Unknown ())) "empty reason rejected";
  let success = outcome ~effect_verified:true "completed" "COMPLETED" in
  check (success.outcome_state = "completed") "success state";
  check (success.outcome_reason = "COMPLETED") "success reason";
  check (success.outcome_certainty = Committed) "success certainty";
  print_endline "test_err_03_effect_certainty passed"

let test_obs_01_metric_labels () =
  let open Praxo_core in
  let open Praxo_candidate in
  let labels =
    [("code", "AGENT_MAX_STEPS"); ("category", "resource");
     ("operation", "run.execute")] in
  check (metric_labels labels = labels) "valid metric labels";
  let rejected labels =
    try ignore (metric_labels labels); false
    with Invalid_argument _ -> true in
  List.iter (fun extra ->
    check (rejected (labels @ [extra])) ("reject metric label " ^ fst extra))
    [("runId", "run-1"); ("sessionId", "s-1"); ("message", "raw");
     ("toolName", "echo"); ("url", "https://example.invalid");
     ("arguments", "{}"); ("cause", "credential=do-not-export")];
  check (rejected [("code", "AGENT_MAX_STEPS"); ("category", "resource")])
    "missing metric label rejected";
  check (rejected [("code", "AGENT_MAX_STEPS"); ("category", "resource");
                   ("operation", "tool.invoke")]) "operation mismatch rejected";
  check (rejected [("code", "AGENT_MAX_STEPS"); ("category", "governance");
                   ("operation", "run.execute")]) "category mismatch rejected";
  check (rejected [("code", "NOT_A_CATALOG_CODE"); ("category", "internal");
                   ("operation", "run.execute")]) "unknown code rejected";
  let error = Core_error ("TOOL_INVOCATION_FAILED",
                          "credential=do-not-export") in
  let from_error = metric_labels_from_error error in
  check (from_error =
    [("code", "TOOL_INVOCATION_FAILED"); ("category", "tool");
     ("operation", "tool.invoke")]) "metric labels from error";
  check (not (List.exists (fun (_, value) ->
    value = "credential=do-not-export") from_error))
    "raw cause excluded from metric labels";
  print_endline "test_obs_01_metric_labels passed"

let test_tool_binding_isolation () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "tool-binding" [] in
  let check_bound all_at_assembly =
    let original_calls = ref 0 in
    let replacement_calls = ref 0 in
    let original = tool_make "echo" "original" (fun _ ->
      incr original_calls; String "original") in
    let replacement = tool_make "echo" "replacement" (fun _ ->
      incr replacement_calls; String "replacement") in
    let registry = ref [original] in
    let seen = ref [] in
    let step = ref 0 in
    let model = {
      generate = (fun request ->
        seen := request.request_tools;
        incr step;
        if !step = 1 then
          response_make
            (assistant_message "" [tool_invocation_make "c1" "echo" Null])
            (usage_make 0 0)
        else
          response_make (assistant_message "done" []) (usage_make 0 0));
      generate_stream = None;
    } in
    let base = { (agent_options model) with
      agent_tools = !registry;
      agent_policy = Some (fun _ -> true) } in
    let candidate =
      if all_at_assembly then
        { (options model) with
          base;
          scope = None;
          allow_all_tools = true }
      else
        { (options model) with
          base;
          scope = Some ["echo"] }
    in
    registry := [replacement];
    let result = run candidate session "go" in
    check (result.result_output = "done") "binding output";
    check (!original_calls = 1) "binding original invoked";
    check (!replacement_calls = 0) "binding replacement not invoked";
    (match !seen with
     | [spec] ->
         check (spec.spec_name = "echo") "binding advertised name";
         check (spec.spec_description = "original") "binding advertised description"
     | _ -> check false "binding advertised count")
  in
  check_bound false;
  check_bound true;

  let original_calls = ref 0 in
  let replacement_calls = ref 0 in
  let original = tool_make "echo" "original" (fun _ ->
    incr original_calls; String "original") in
  let replacement = tool_make "echo" "replacement" (fun _ ->
    incr replacement_calls; String "replacement") in
  let seen = ref [] in
  let step = ref 0 in
  let model = {
    generate = (fun request ->
      seen := request.request_tools;
      incr step;
      if !step = 1 then
        response_make
          (assistant_message "" [tool_invocation_make "c1" "echo" Null])
          (usage_make 0 0)
      else
        response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let duplicate = { (options model) with
    base = { (agent_options model) with
      agent_tools = [original; replacement];
      agent_policy = Some (fun _ -> true) };
    scope = Some ["echo"] } in
  let result = run duplicate session "go" in
  check (result.result_output = "done") "duplicate binding output";
  check (!original_calls = 1 && !replacement_calls = 0)
    "duplicate binding keeps original";
  (match !seen with
   | [spec] ->
       check (spec.spec_description = "original")
         "duplicate binding advertises original"
   | _ -> check false "duplicate binding advertised count");

  let ordered = ref [] in
  let order_model = {
    generate = (fun request ->
      ordered := List.map (fun spec -> spec.spec_name) request.request_tools;
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let order_candidate = { (options order_model) with
    base = { (agent_options order_model) with
      agent_tools = [
        tool_make "zebra" "Zebra" (fun _ -> Null);
        tool_make "alpha" "Alpha" (fun _ -> Null)
      ];
      agent_policy = Some (fun _ -> true) };
    scope = Some ["zebra"; "alpha"] } in
  check ((run order_candidate session "go").result_output = "done")
    "ordered binding output";
  check (!ordered = ["alpha"; "zebra"]) "deterministic sorted specs";
  print_endline "test_tool_binding_isolation passed"

let test_agent_stream_projections () =
  let open Praxo_core in
  let run_case candidate_mode =
    let session = session_make "stream-session" [] in
    let echo = tool_make "echo" "Echo" (fun arguments -> arguments) in
    let step = ref 0 in
    let model = {
      generate = (fun _ ->
        incr step;
        if !step = 1 then
          response_make (assistant_message "" [
            tool_invocation_make "c1" "echo"
              (Object [("value", String "x")])]) (usage_make 0 0)
        else
          response_make (assistant_message "done" []) (usage_make 0 0));
      generate_stream = None;
    } in
    let parts = ref [] in
    let base = { (agent_options model) with
      agent_tools = [echo];
      agent_policy = Some (fun _ -> true);
      agent_on_stream = Some (fun part -> parts := !parts @ [part]) } in
    let result =
      if candidate_mode then
        let candidate = { (Praxo_candidate.options model) with
          base;
          scope = Some ["echo"] } in
        Praxo_candidate.run candidate session "go"
      else run_agent base session "go"
    in
    let label = if candidate_mode then "candidate" else "legacy" in
    check (result.result_output = "done") (label ^ " stream output");
    check (result.result_steps = 2) (label ^ " stream steps");
    let kinds = List.map (fun part -> part.part_kind) !parts in
    check (kinds = ["values"; "messages"; "tasks"; "tasks"; "updates";
                    "messages"; "checkpoint"]) (label ^ " stream kinds");
    List.iter (fun part ->
      check (part.part_run_id = result.result_run_id) (label ^ " part run id");
      check (part.part_session_id = "stream-session") (label ^ " part session");
      check (String.length part.part_at > 0 &&
             part.part_at.[String.length part.part_at - 1] = 'Z')
        (label ^ " part timestamp")) !parts;
    let part_at index = List.nth !parts index in
    let values = part_at 0 in
    check (values.part_step = 0) (label ^ " values step");
    check (json_equal values.part_data (Object [
      ("prompt", String "go");
      ("messages", Number 1.)])) (label ^ " values data");
    let first_message = part_at 1 in
    check (first_message.part_step = 1) (label ^ " first message step");
    check (field "role" first_message.part_data = Some (String "assistant"))
      (label ^ " first message role");
    (match field "toolCalls" first_message.part_data with
     | Some (Array [call]) ->
         check (field "name" call = Some (String "echo"))
           (label ^ " first message tool call")
     | _ -> check false (label ^ " first message tool calls"));
    let task_start = part_at 2 in
    check (task_start.part_step = 1) (label ^ " task start step");
    check (json_equal task_start.part_data (Object [
      ("status", String "start");
      ("name", String "echo");
      ("arguments", Object [("value", String "x")])]))
      (label ^ " task start data");
    let task_end = part_at 3 in
    check (task_end.part_step = 1) (label ^ " task end step");
    check (json_equal task_end.part_data (Object [
      ("status", String "end");
      ("name", String "echo");
      ("result", Object [("value", String "x")])]))
      (label ^ " task end data");
    check (field "error" task_end.part_data = None) (label ^ " task end no error");
    let updates = part_at 4 in
    check (updates.part_step = 1) (label ^ " updates step");
    check (json_equal updates.part_data (Object [
      ("messages", Number 3.);
      ("tool", String "echo")])) (label ^ " updates data");
    let final_message = part_at 5 in
    check (final_message.part_step = 2) (label ^ " final message step");
    check (field "content" final_message.part_data = Some (String "done"))
      (label ^ " final message content");
    let checkpoint = part_at 6 in
    check (checkpoint.part_step = 2) (label ^ " checkpoint step");
    check (field "run_id" checkpoint.part_data =
           Some (String result.result_run_id)) (label ^ " checkpoint run id");
    check (field "output" checkpoint.part_data = Some (String "done"))
      (label ^ " checkpoint output");
    check (field "steps" checkpoint.part_data = Some (Number 2.))
      (label ^ " checkpoint steps");
    (match field "usage" checkpoint.part_data with
     | Some usage ->
         check (field "input_tokens" usage = Some (Number 0.) &&
                field "output_tokens" usage = Some (Number 0.))
           (label ^ " checkpoint usage")
     | None -> check false (label ^ " checkpoint usage object"))
  in
  run_case false;
  run_case true;

  let order = ref [] in
  let model = {
    generate = (fun _ ->
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let base = { (agent_options model) with
    agent_policy = Some (fun _ -> true);
    agent_events = Some (fun event ->
      order := !order @ ["event:" ^ event.event_type]);
    agent_on_stream = Some (fun part ->
      order := !order @ ["stream:" ^ part.part_kind]) } in
  let candidate = { (Praxo_candidate.options model) with
    base;
    scope = Some [] } in
  ignore (Praxo_candidate.run candidate (session_make "order" []) "go");
  check (!order = [
    "stream:values"; "event:run.started"; "stream:messages";
    "stream:checkpoint"; "event:run.completed"
  ]) "stream projection ordering";
  print_endline "test_agent_stream_projections passed"

let test_agent_stream_failures () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "stream-failure" [] in
  let expect code thunk =
    try
      ignore (thunk ());
      fail ("expected " ^ code)
    with Execution_failure failure ->
      check (failure.failure_code = code)
        ("expected " ^ code ^ ", got " ^ failure.failure_code);
      failure
  in
  let native = Failure "stream callback down" in
  let model = static_model "ok" in

  let legacy_events = ref [] in
  let legacy = { (agent_options model) with
    agent_events = Some (fun event ->
      legacy_events := !legacy_events @ [event.event_type]);
    agent_on_stream = Some (fun part ->
      if part.part_kind = "messages" then raise native) } in
  (try ignore (run_agent legacy session "go"); fail "legacy callback failure"
   with error -> check (error == native) "legacy propagates callback error");
  check (List.mem "run.failed" !legacy_events) "legacy failure event";

  let legacy_tool_primary = Failure "legacy tool failure" in
  let legacy_tool_model = scripted_model [
    response_make (assistant_message "" [
      tool_invocation_make "c1" "boom" Null]) (usage_make 0 0)] in
  let legacy_tool_parts = ref [] in
  let legacy_tool = { (agent_options legacy_tool_model) with
    agent_tools = [tool_make "boom" "Boom" (fun _ -> raise legacy_tool_primary)];
    agent_on_stream = Some (fun part -> legacy_tool_parts := !legacy_tool_parts @ [part]) } in
  (try ignore (run_agent legacy_tool session "go"); fail "legacy tool failure"
   with error -> check (error == legacy_tool_primary)
       "legacy tool error preserved");
  (match List.rev !legacy_tool_parts with
   | part :: _ when part.part_kind = "tasks" ->
       check (field "status" part.part_data = Some (String "end"))
         "legacy failed task end status";
       check (field "name" part.part_data = Some (String "boom"))
         "legacy failed task end name";
       check (field "result" part.part_data = Some Null)
         "legacy failed task end result";
       check (field "error" part.part_data =
              Some (String (Printexc.to_string legacy_tool_primary)))
         "legacy failed task end error"
   | _ -> check false "legacy failed task end emitted");

  let model_calls = ref 0 in
  let counting = {
    generate = (fun _ ->
      incr model_calls;
      response_make (assistant_message "ok" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let values_fail = { (options counting) with
    allow_no_policy = true;
    scope = Some [];
    base = { (agent_options counting) with
      agent_on_stream = Some (fun part ->
        if part.part_kind = "values" then raise native) } } in
  let failure = expect "STREAM_DELIVERY_FAILED" (fun () ->
    run values_fail session "go") in
  check (failure.failure_operation = "stream.deliver")
    "candidate stream delivery operation";
  check (failure.failure_cause == native) "candidate stream delivery cause";
  check (!model_calls = 0) "values callback failure aborts before model";

  let completion_events = ref [] in
  let checkpoint_fail = { (options counting) with
    allow_no_policy = true;
    scope = Some [];
    base = { (agent_options counting) with
      agent_events = Some (fun event ->
        completion_events := !completion_events @ [event.event_type]);
      agent_on_stream = Some (fun part ->
        if part.part_kind = "checkpoint" then raise native) } } in
  let failure = expect "STREAM_DELIVERY_FAILED" (fun () ->
    run checkpoint_fail session "go") in
  check (failure.failure_operation = "stream.deliver")
    "checkpoint delivery operation";
  check (!completion_events = ["run.started"; "run.failed"])
    "checkpoint failure emits run.failed without run.completed";

  let first_tool_failure = Failure "first tool failure" in
  let stream_failure = Failure "tasks stream down" in
  let tools = [
    tool_make "fail" "Fail" (fun _ -> raise first_tool_failure);
    tool_make "ok" "Ok" (fun _ -> String "ok-result");
  ] in
  let step = ref 0 in
  let batch_model = {
    generate = (fun _ ->
      incr step;
      if !step = 1 then
        response_make (assistant_message "" [
          tool_invocation_make "one" "fail" Null;
          tool_invocation_make "two" "ok" Null]) (usage_make 0 0)
      else response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let stream_failed = ref false in
  let precedence = { (options batch_model) with
    base = { (agent_options batch_model) with
      agent_tools = tools;
      agent_policy = Some (fun _ -> true);
      agent_on_stream = Some (fun part ->
        if part.part_kind = "tasks" &&
           field "status" part.part_data = Some (String "end") &&
           field "name" part.part_data = Some (String "ok") then begin
          stream_failed := true;
          raise stream_failure
        end) };
    scope = Some ["fail"; "ok"] } in
  let failure = expect "TOOL_INVOCATION_FAILED" (fun () ->
    run precedence session "go") in
  check !stream_failed "tasks end callback failure observed";
  check (failure.failure_operation = "tool.invoke")
    "first tool failure operation preserved";
  check (failure.failure_cause == first_tool_failure)
    "first tool failure cause preserved";
  print_endline "test_agent_stream_failures passed"

let test_p03_execution_deadline_outcome () =
  let open Praxo_core in
  let open Praxo_candidate in
  let session = session_make "p03" [] in
  let ledger = memory_outcome_ledger () in
  let seen_remaining = ref None in
  let seen_owned = ref false in
  let model = {
    generate = (fun _ ->
      seen_remaining := remaining_time ();
      seen_owned := deadline_owned ();
      response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with
      agent_deadline = Some 1.0;
      agent_outcome_ledger = Some (outcome_ledger_of_memory ledger) } } in
  let result = run candidate session "go" in
  check (result.result_output = "done") "p03 deadline success output";
  (match !seen_remaining with
   | Some value -> check (value > 0.0) "p03 deadline remaining propagated"
   | None -> check false "p03 deadline remaining present");
  check !seen_owned "p03 deadline owned propagated";
  check (not (deadline_expired ())) "p03 deadline cleared expired";
  check (current_deadline () = None) "p03 deadline cleared context";
  (match memory_outcome_ledger_records ledger with
   | [record] ->
       check (record.outcome_state = "succeeded") "p03 success ledger state";
       check (record.outcome_reason = "OK") "p03 success ledger reason";
       check (record.outcome_effect_certainty = "unknown")
         "p03 success ledger certainty";
       check (not record.outcome_retry_authorized) "p03 success ledger retry"
   | _ -> check false "p03 success ledger record count");

  let expired_ledger = memory_outcome_ledger () in
  let slow_model = {
    generate = (fun _ ->
      Unix.sleepf 0.05;
      response_make (assistant_message "late" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let expired_candidate = { (options slow_model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options slow_model) with
      agent_deadline = Some 0.01;
      agent_outcome_ledger = Some (outcome_ledger_of_memory expired_ledger) } } in
  let expired_failure =
    try ignore (run expired_candidate session "go"); fail "p03 deadline expected"
    with Execution_failure failure -> failure in
  check (expired_failure.failure_code = "AGENT_DEADLINE_EXCEEDED")
    "p03 deadline code";
  check (expired_failure.failure_category = "lifecycle")
    "p03 deadline category";
  check (expired_failure.failure_operation = "run.execute")
    "p03 deadline operation";
  check (not (deadline_expired ())) "p03 expired deadline cleared";
  check (current_deadline () = None) "p03 expired deadline context cleared";
  (match memory_outcome_ledger_records expired_ledger with
   | [record] ->
       check (record.outcome_state = "failed") "p03 deadline ledger state";
       check (record.outcome_reason = "AGENT_DEADLINE_EXCEEDED")
         "p03 deadline ledger reason";
       check (not record.outcome_retry_authorized)
         "p03 deadline ledger retry"
   | _ -> check false "p03 deadline ledger count");

  let immediate_candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with agent_deadline = Some 0.0 } } in
  (try ignore (run immediate_candidate session "go");
     fail "p03 non-positive deadline expected"
   with Execution_failure failure ->
     check (failure.failure_code = "AGENT_DEADLINE_EXCEEDED")
       "p03 non-positive deadline code");

  let cancelled = ref true in
  let cancel_ledger = memory_outcome_ledger () in
  let cancel_candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    cancellation = Some (fun () -> !cancelled);
    base = { (agent_options model) with
      agent_outcome_ledger = Some (outcome_ledger_of_memory cancel_ledger) } } in
  (try ignore (run cancel_candidate session "go");
     fail "p03 cancellation expected"
   with Execution_failure failure ->
     check (failure.failure_code = "AGENT_CANCELLED") "p03 cancellation code");
  (match memory_outcome_ledger_records cancel_ledger with
   | [record] ->
       check (record.outcome_state = "cancelled") "p03 cancellation ledger state";
       check (record.outcome_reason = "AGENT_CANCELLED")
         "p03 cancellation ledger reason"
   | _ -> check false "p03 cancellation ledger count");

  let primary = Failure "p03 primary" in
  let ledger_failure = Failure "p03 ledger secondary" in
  let primary_model = {
    generate = (fun _ -> raise primary);
    generate_stream = None;
  } in
  let failing_ledger = {
    record_outcome = (fun _ -> raise ledger_failure);
  } in
  let primary_candidate = { (options primary_model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options primary_model) with
      agent_outcome_ledger = Some failing_ledger } } in
  (try ignore (run primary_candidate session "go");
     fail "p03 primary failure expected"
   with error ->
     (match error with
      | Execution_failure failure ->
          check (failure.failure_code = "AGENT_MODEL_FAILED")
            "p03 primary code preserved";
          check (failure.failure_cause == primary) "p03 primary cause preserved"
      | _ -> check false "p03 primary failure type");
     check (List.exists (fun item -> item == ledger_failure)
       (secondary_errors error)) "p03 ledger failure secondary");

  let cleanup = Failure "p03 cleanup secondary" in
  let cleanup_candidate = { (options model) with
    scope = Some [];
    allow_no_policy = true;
    base = { (agent_options model) with
      agent_events = Some (fun event ->
        if event.event_type = "run.failed" then raise primary) };
    cancellation = Some (fun () -> true);
    cleanups = [(fun _ _ -> raise cleanup)] } in
  (try ignore (run cleanup_candidate session "go");
     fail "p03 cleanup secondary expected"
   with error ->
     (match error with
      | Execution_failure failure ->
          check (failure.failure_code = "AGENT_CANCELLED")
            "p03 cancellation preserved"
      | _ -> check false "p03 cleanup primary type");
     check (List.exists (fun item -> item == cleanup)
       (secondary_errors error)) "p03 cleanup failure secondary");

  let validated = memory_outcome_ledger () in
  let valid_record = {
    outcome_run_id = "run-validation";
    outcome_session_id = "s";
    outcome_state = "failed";
    outcome_reason = "TOOL_RESULT";
    outcome_effect_certainty = "committed";
    outcome_retry_authorized = true;
  } in
  memory_outcome_ledger_record validated valid_record;
  (match memory_outcome_ledger_load validated "run-validation" with
   | Some loaded ->
       check (loaded.outcome_run_id = "run-validation") "p03 ledger load"
   | None -> check false "p03 ledger load present");
  check (List.length (memory_outcome_ledger_records validated) = 1)
    "p03 ledger all records";
  let rejects record =
    try validate_outcome_record record; false
    with Invalid_argument _ -> true in
  check (rejects { valid_record with outcome_run_id = "" })
    "p03 ledger run id required";
  check (rejects { valid_record with outcome_state = "bogus" })
    "p03 ledger state validated";
  check (rejects { valid_record with outcome_reason = "" })
    "p03 ledger reason required";
  check (rejects { valid_record with outcome_effect_certainty = "bogus" })
    "p03 ledger certainty validated";
  check (rejects { valid_record with
                   outcome_effect_certainty = "unknown";
                   outcome_retry_authorized = true })
    "p03 ledger unknown retry rejected";
  print_endline "test_p03_execution_deadline_outcome passed"

let test_execution_correlation () =
  check (Praxo_core.current_correlation () = None) "correlation absent before run";
  let child_seen = ref None in
  let child_model = {
    Praxo_core.generate = (fun _ ->
      child_seen := Praxo_core.current_correlation ();
      Praxo_core.response_make (Praxo_core.assistant_message "child" [])
        (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let child_options = Praxo_core.agent_options child_model in
  let parent_seen = ref None in
  let parent_after = ref None in
  let tool_seen = ref [] in
  let policy_seen = ref [] in
  let calls = ref 0 in
  let parent_model = {
    Praxo_core.generate = (fun _ ->
      incr calls;
      if !calls = 1 then begin
        parent_seen := Praxo_core.current_correlation ();
        ignore (Praxo_core.run_agent child_options
          (Praxo_core.session_make "child-session" []) "child");
        parent_after := Praxo_core.current_correlation ();
        Praxo_core.response_make
          (Praxo_core.assistant_message "" [
             Praxo_core.tool_invocation_make "c1" "echo" (Praxo_core.Object [])])
          (Praxo_core.usage_make 0 0)
      end else
        Praxo_core.response_make (Praxo_core.assistant_message "done" [])
          (Praxo_core.usage_make 0 0));
    generate_stream = None;
  } in
  let options = {
    (Praxo_core.agent_options parent_model) with
    Praxo_core.agent_action_policy = Some (fun _ ->
      policy_seen := Praxo_core.current_correlation () :: !policy_seen;
      { Praxo_core.decision_allowed = true; decision_reason = "" });
    Praxo_core.agent_tools = [
      Praxo_core.tool_make "echo" "Echo" (fun arguments ->
        tool_seen := Praxo_core.current_correlation () :: !tool_seen;
        arguments);
    ];
    Praxo_core.agent_allowed_tools = ["echo"];
  } in
  let result = Praxo_core.run_agent options
    (Praxo_core.session_make "parent-session" []) "go" in
  check (Praxo_core.current_correlation () = None) "correlation cleared after run";
  let parent_correlation = {
    Praxo_core.correlation_run_id = result.Praxo_core.result_run_id;
    correlation_root_run_id = result.Praxo_core.result_run_id;
    correlation_parent_run_id = "";
    correlation_session_id = "parent-session";
  } in
  check (!parent_seen = Some parent_correlation) "parent model correlation";
  check (!parent_after = Some parent_correlation) "parent correlation restored after nested run";
  check (!policy_seen <> [] &&
    List.for_all (fun item -> item = Some parent_correlation) !policy_seen)
    "policy correlation";
  check (!tool_seen <> [] &&
    List.for_all (fun item -> item = Some parent_correlation) !tool_seen)
    "tool correlation";
  (match !child_seen with
  | None -> fail "child correlation missing"
  | Some child ->
      check (child.correlation_run_id <> "" &&
        child.correlation_run_id <> parent_correlation.correlation_run_id)
        "child run id distinct";
      check (child.correlation_root_run_id =
        parent_correlation.correlation_run_id)
        "child root inheritance";
      check (child.correlation_parent_run_id =
        parent_correlation.correlation_run_id)
        "child parent linkage";
      check (child.correlation_session_id = "child-session") "child session");
  let error_seen = ref None in
  let failing_model = {
    Praxo_core.generate = (fun _ ->
      error_seen := Praxo_core.current_correlation ();
      raise (Praxo_core.Core_error ("MODEL_ERROR", "boom")));
    generate_stream = None;
  } in
  (try
     ignore (Praxo_core.run_agent (Praxo_core.agent_options failing_model)
       (Praxo_core.session_make "error-session" []) "go");
     fail "failing model did not raise"
   with Praxo_core.Core_error (code, _) ->
     check (code = "MODEL_ERROR") "failing model code");
  check (!error_seen <> None) "correlation visible during failing callback";
  check (Praxo_core.current_correlation () = None)
    "correlation restored after callback error";
  print_endline "test_execution_correlation passed"

let test_candidate_execution_correlation () =
  let open Praxo_core in
  let open Praxo_candidate in
  check (current_correlation () = None)
    "candidate correlation absent before run";
  let model_seen = ref None in
  let policy_seen = ref [] in
  let model_middleware_seen = ref [] in
  let tool_middleware_seen = ref [] in
  let tool_seen = ref [] in
  let cleanup_seen = ref [] in
  let step = ref 0 in
  let inner = {
    generate = (fun _ ->
      model_seen := current_correlation ();
      incr step;
      if !step = 1 then
        response_make (assistant_message "" [
          tool_invocation_make "c1" "echo" Null]) (usage_make 0 0)
      else
        response_make (assistant_message "done" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let tool = tool_make "echo" "Echo" (fun arguments ->
    tool_seen := current_correlation () :: !tool_seen;
    arguments) in
  let base = { (agent_options inner) with
    agent_tools = [tool];
    agent_policy = Some (fun _ ->
      policy_seen := current_correlation () :: !policy_seen;
      true)
  } in
  let middleware = fun next -> {
    next with
    generate = (fun request ->
      model_middleware_seen :=
        current_correlation () :: !model_middleware_seen;
      next.generate request)
  } in
  let candidate = {
    (options inner) with
    base;
    scope = Some ["echo"];
    model_middleware = [middleware];
    tool_middleware = [
      (fun invocation ->
        tool_middleware_seen :=
          current_correlation () :: !tool_middleware_seen;
        invocation)
    ];
    cleanups = [
      (fun _result _error ->
        cleanup_seen := current_correlation () :: !cleanup_seen)
    ];
  } in
  let result = run candidate (session_make "candidate-parent" []) "go" in
  check (current_correlation () = None)
    "candidate correlation cleared after run";
  let expected = {
    correlation_run_id = result.result_run_id;
    correlation_root_run_id = result.result_run_id;
    correlation_parent_run_id = "";
    correlation_session_id = "candidate-parent";
  } in
  check (!model_seen = Some expected) "candidate model correlation";
  check (!policy_seen <> [] &&
    List.for_all (fun item -> item = Some expected) !policy_seen)
    "candidate policy correlation";
  check (!model_middleware_seen <> [] &&
    List.for_all (fun item -> item = Some expected) !model_middleware_seen)
    "candidate model middleware correlation";
  check (!tool_middleware_seen <> [] &&
    List.for_all (fun item -> item = Some expected) !tool_middleware_seen)
    "candidate tool middleware correlation";
  check (!tool_seen <> [] &&
    List.for_all (fun item -> item = Some expected) !tool_seen)
    "candidate tool correlation";
  check (!cleanup_seen <> [] &&
    List.for_all (fun item -> item = Some expected) !cleanup_seen)
    "candidate cleanup correlation";

  let child_seen = ref None in
  let child_model = {
    generate = (fun _ ->
      child_seen := current_correlation ();
      response_make (assistant_message "child" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let child_candidate = { (options child_model) with
    allow_no_policy = true;
    scope = Some [] } in
  let parent_before = ref None in
  let parent_after = ref None in
  let child_result = ref None in
  let parent_model = {
    generate = (fun _ ->
      parent_before := current_correlation ();
      child_result := Some (run child_candidate
        (session_make "child-session" []) "child");
      parent_after := current_correlation ();
      response_make (assistant_message "parent" []) (usage_make 0 0));
    generate_stream = None;
  } in
  let parent_candidate = { (options parent_model) with
    allow_no_policy = true;
    scope = Some [] } in
  let parent_result = run parent_candidate
    (session_make "parent-session" []) "parent" in
  check (current_correlation () = None)
    "candidate nested correlation cleared";
  let parent_expected = {
    correlation_run_id = parent_result.result_run_id;
    correlation_root_run_id = parent_result.result_run_id;
    correlation_parent_run_id = "";
    correlation_session_id = "parent-session";
  } in
  check (!parent_before = Some parent_expected)
    "candidate nested parent correlation";
  check (!parent_after = !parent_before)
    "candidate nested restores parent correlation";
  (match !child_result, !child_seen with
   | Some child_result, Some child ->
       check (child.correlation_run_id = child_result.result_run_id)
         "candidate child run id";
       check (child.correlation_run_id <> parent_result.result_run_id)
         "candidate child distinct run id";
       check (child.correlation_root_run_id = parent_result.result_run_id)
         "candidate child root inheritance";
       check (child.correlation_parent_run_id = parent_result.result_run_id)
         "candidate child parent linkage";
       check (child.correlation_session_id = "child-session")
         "candidate child session"
   | _ -> check false "candidate nested correlation missing");

  let error_seen = ref None in
  let failing_model = {
    generate = (fun _ ->
      error_seen := current_correlation ();
      raise (Failure "boom"));
    generate_stream = None;
  } in
  let failing_candidate = { (options failing_model) with
    allow_no_policy = true;
    scope = Some [] } in
  let failure_code =
    try
      ignore (run failing_candidate (session_make "error-session" []) "go");
      fail "failing candidate did not raise"
    with Execution_failure failure -> failure.failure_code
  in
  check (failure_code = "AGENT_MODEL_FAILED")
    "candidate failing model code";
  check (!error_seen <> None)
    "candidate correlation visible during failing callback";
  check (current_correlation () = None)
    "candidate correlation restored after callback error";
  print_endline "test_candidate_execution_correlation passed"

let () =
  let root = if Array.length Sys.argv > 1 then Sys.argv.(1) else "../../spec" in
  let plugin =
    if Array.length Sys.argv > 2 then Sys.argv.(2)
    else match Sys.getenv_opt "PRAXO_PLUGIN" with
      | Some value -> value
      | None -> Filename.concat "build" (if Sys.win32 then "process_plugin.exe" else "process_plugin")
  in
  test_json ();
  test_toolcall root;
  test_schema root;
  test_manifest root;
  test_memory root;
  test_event root;
  test_stream root;
  test_checkpoint root;
  test_policy root;
  test_context root;
  test_middleware root;
  test_agent_loop root;
  test_pii_redacted_sink ();
  test_pii_tool_args ();
  test_agent_middleware ();
  test_agent_failures ();
  test_agent_hitl ();
  test_tool_spec_provider ();
  test_agent_safe_defaults ();
  test_mcp ();
  test_seams ();
  test_candidate ();
  test_gov_04_retained_configuration ();
  test_exec_01_effective_call_history ();
  test_exec_02_model_middleware_order ();
  test_exec_03_batch_outcome_observation ();
  test_exec_04_cancellation_commit_ordering ();
  test_exec_05_primary_error_precedence ();
  test_exec_06_completion_delivery_failure ();
  test_err_03_effect_certainty ();
  test_obs_01_metric_labels ();
  test_tool_binding_isolation ();
  test_agent_stream_projections ();
  test_agent_stream_failures ();
  test_p03_execution_deadline_outcome ();
  test_execution_correlation ();
  test_candidate_execution_correlation ();
  Praxo_adapter_tests.test_openai_adapter ();
  Praxo_adapter_tests.test_anthropic_adapter ();
  Praxo_adapter_tests.test_gemini_adapter ();
  Praxo_adapter_tests.test_plugin_process plugin;
  Praxo_adapter_tests.test_harmovela ();
  Praxo_adapter_tests.test_kelivela_adapter ();
  print_endline "OCaml Core tests passed"
