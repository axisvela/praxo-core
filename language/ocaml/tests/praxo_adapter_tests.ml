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
  match field name value with
  | Some (Praxo_core.String text) -> text
  | _ -> fail ("missing string " ^ name)

let array_field name value =
  match field name value with
  | Some (Praxo_core.Array items) -> items
  | _ -> fail ("missing array " ^ name)

let check_code expected thunk =
  try ignore (thunk ()); check (expected = "") ("expected error " ^ expected)
  with Praxo_core.Core_error (code, _) -> check (code = expected) ("error code " ^ code)

let test_openai_adapter () =
  let captured = ref None in
  let transport http =
    captured := Some http;
    {
      Praxo_core.http_status = 200;
      http_body = "{\"choices\":[{\"message\":{\"content\":\"done\",\"tool_calls\":[{\"id\":\"call-1\",\"type\":\"function\",\"function\":{\"name\":\"echo\",\"arguments\":\"{\\\"text\\\":\\\"hi\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":3,\"completion_tokens\":2}}";
    }
  in
  let config = {
    Praxo_core.openai_base_url = "https://api.example.com/v1/";
    openai_model = "test-model";
    openai_api_key = Some "secret";
    openai_tool_choice = Some "auto";
  } in
  let request = Praxo_core.request_make
    [
      Praxo_core.text_message "user" "hi";
      Praxo_core.tool_message "{}" "call-1";
    ]
    [Praxo_core.tool_spec_make "echo" "Echo"] in
  let response = Praxo_core.openai_generate config transport request in
  check (response.Praxo_core.response_message.Praxo_core.message_content = "done") "openai content";
  check (response.Praxo_core.response_usage.Praxo_core.input_tokens = 3 &&
         response.Praxo_core.response_usage.Praxo_core.output_tokens = 2) "openai usage";
  (match response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] ->
       check (call.Praxo_core.invocation_id = "call-1") "openai call id";
       check (call.Praxo_core.invocation_name = "echo") "openai call name";
       check (Praxo_core.json_equal call.Praxo_core.invocation_arguments
         (Praxo_core.Object [("text", Praxo_core.String "hi")])) "openai call arguments"
   | _ -> fail "openai call count");
  let http = match !captured with Some value -> value | None -> fail "openai transport" in
  check (http.Praxo_core.http_method = "POST") "openai method";
  check (http.Praxo_core.http_url = "https://api.example.com/v1/chat/completions") "openai url";
  check (List.assoc_opt "Authorization" http.Praxo_core.http_headers = Some "Bearer secret") "openai auth";
  let payload = Praxo_core.parse_json http.Praxo_core.http_payload in
  check (string_field "model" payload = "test-model") "openai model";
  check (string_field "tool_choice" payload = "auto") "openai tool choice";
  let payload_messages = array_field "messages" payload in
  check (List.length payload_messages = 2) "openai messages";
  check (string_field "tool_call_id" (List.nth payload_messages 1) = "call-1") "openai tool id";
  let payload_tools = array_field "tools" payload in
  check (List.length payload_tools = 1) "openai tools";
  check (string_field "name"
    (match field "function" (List.hd payload_tools) with
     | Some value -> value
     | None -> fail "openai function") = "echo") "openai tool name";
  let error_transport _ = { Praxo_core.http_status = 503; http_body = "down" } in
  check_code "PROVIDER_HTTP" (fun () ->
    ignore (Praxo_core.openai_generate config error_transport request));
  let missing = { config with Praxo_core.openai_base_url = "" } in
  check_code "PROVIDER_HTTP" (fun () ->
    ignore (Praxo_core.openai_generate missing (fun _ -> fail "openai transport called") request));
  let invalid_transport _ = {
    Praxo_core.http_status = 200;
    http_body = "{\"choices\":[{\"message\":{\"tool_calls\":[{\"id\":\"c\",\"function\":{\"name\":\"x\",\"arguments\":\"{bad\"}}]}}]}";
  } in
  check_code "PROVIDER_RESPONSE" (fun () ->
    ignore (Praxo_core.openai_generate config invalid_transport request));
  let stream_transport http =
    captured := Some http;
    {
      Praxo_core.http_status = 200;
      http_body = "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n\
        data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n\
        data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call-1\",\"function\":{\"name\":\"ec\",\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n\
        data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}],\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n\
        data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n\
        data: [DONE]\n\n";
    }
  in
  let model = Praxo_core.openai_model config stream_transport in
  let deltas = ref [] in
  let stream_response =
    match model.Praxo_core.generate_stream with
    | Some stream -> stream request (fun delta -> deltas := !deltas @ [delta])
    | None -> fail "openai stream callback"
  in
  let http = match !captured with Some value -> value | None -> fail "openai stream transport" in
  let payload = Praxo_core.parse_json http.Praxo_core.http_payload in
  check (match field "stream" payload with Some (Bool true) -> true | _ -> false)
    "openai stream flag";
  check (!deltas = ["he"; "llo"]) "openai stream deltas";
  check (stream_response.Praxo_core.response_message.Praxo_core.message_content = "hello")
    "openai stream content";
  (match stream_response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] ->
       check (call.Praxo_core.invocation_id = "call-1") "openai stream call id";
       check (call.Praxo_core.invocation_name = "echo") "openai stream call name";
       check (Praxo_core.json_equal call.Praxo_core.invocation_arguments
         (Praxo_core.Object [("text", Praxo_core.String "hi")])) "openai stream call arguments"
   | _ -> fail "openai stream call count");
  check (stream_response.Praxo_core.response_usage.Praxo_core.input_tokens = 4 &&
         stream_response.Praxo_core.response_usage.Praxo_core.output_tokens = 2)
    "openai stream usage";
  print_endline "test_openai_adapter passed"

let test_anthropic_adapter () =
  let captured = ref None in
  let transport http =
    captured := Some http;
    {
      Praxo_core.http_status = 200;
      http_body = "{\"content\":[{\"type\":\"text\",\"text\":\"hello\"},{\"type\":\"tool_use\",\"id\":\"tool-1\",\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":3,\"output_tokens\":4}}";
    }
  in
  let config = {
    Praxo_core.anthropic_base_url = "https://api.anthropic.com/";
    anthropic_model = "claude-test";
    anthropic_api_key = "ak";
    anthropic_version = "2023-06-01";
    anthropic_max_tokens = 1024;
    anthropic_tool_choice = Some "auto";
  } in
  let request = Praxo_core.request_make
    [Praxo_core.text_message "system" "be brief"; Praxo_core.text_message "user" "hi"]
    [Praxo_core.tool_spec_make "echo" "Echo"] in
  let response = Praxo_core.anthropic_generate config transport request in
  check (response.Praxo_core.response_message.Praxo_core.message_content = "hello") "anthropic content";
  check (response.Praxo_core.response_usage.Praxo_core.input_tokens = 3) "anthropic usage";
  (match response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] ->
       check (call.Praxo_core.invocation_id = "tool-1") "anthropic call id";
       check (call.Praxo_core.invocation_name = "echo") "anthropic call name";
       check (Praxo_core.json_equal call.Praxo_core.invocation_arguments
         (Praxo_core.Object [("text", Praxo_core.String "hi")])) "anthropic arguments"
   | _ -> fail "anthropic call count");
  let http = match !captured with Some value -> value | None -> fail "anthropic transport" in
  check (http.Praxo_core.http_url = "https://api.anthropic.com/v1/messages") "anthropic url";
  check (List.assoc_opt "x-api-key" http.Praxo_core.http_headers = Some "ak") "anthropic key";
  let payload = Praxo_core.parse_json http.Praxo_core.http_payload in
  check (string_field "model" payload = "claude-test") "anthropic model";
  check (string_field "system" payload = "be brief") "anthropic system";
  check (List.length (array_field "tools" payload) = 1) "anthropic tools";
  let block_request = Praxo_core.request_make
    [{ (Praxo_core.text_message "user" "") with
       Praxo_core.message_blocks = [Praxo_core.content_block_make "text" (Some "block text")] }] [] in
  let block_payload =
    Praxo_core.parse_json (Praxo_core.anthropic_request config block_request).Praxo_core.http_payload in
  let block_content =
    match array_field "messages" block_payload with
    | message :: _ -> array_field "content" message
    | [] -> fail "anthropic block messages" in
  check (List.exists (fun part -> string_field "text" part = "block text") block_content)
    "anthropic content block";

  let stream_events = [
    {|data: {"type":"message_start","message":{"usage":{"input_tokens":4}}} |};
    {|data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}} |};
    {|data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"he"}} |};
    {|data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"llo"}} |};
    {|data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"call-1","name":"echo","input":{}}} |};
    {|data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"text\":"}} |};
    {|data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"hi\"}"}} |};
    {|data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":2}} |};
    {|data: {"type":"message_stop"} |};
  ] in
  let captured_stream = ref None in
  let stream_transport http =
    captured_stream := Some http;
    { Praxo_core.http_status = 200; http_body = String.concat "\n\n" stream_events }
  in
  let deltas = ref [] in
  let stream_response =
    Praxo_core.anthropic_generate_stream config stream_transport request
      (fun delta -> deltas := !deltas @ [delta])
  in
  check (!deltas = ["he"; "llo"]) "anthropic stream deltas";
  check (stream_response.Praxo_core.response_message.Praxo_core.message_content = "hello") "anthropic stream content";
  check (stream_response.Praxo_core.response_usage.Praxo_core.input_tokens = 4 &&
         stream_response.Praxo_core.response_usage.Praxo_core.output_tokens = 2)
    "anthropic stream usage";
  (match stream_response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] ->
       check (call.Praxo_core.invocation_id = "call-1") "anthropic stream call id";
       check (call.Praxo_core.invocation_name = "echo") "anthropic stream call name";
       check (Praxo_core.json_equal call.Praxo_core.invocation_arguments
         (Praxo_core.Object [("text", Praxo_core.String "hi")])) "anthropic stream arguments"
   | _ -> fail "anthropic stream call count");
  let stream_http = match !captured_stream with Some value -> value | None -> fail "anthropic stream transport" in
  check (List.assoc_opt "Accept" stream_http.Praxo_core.http_headers = Some "text/event-stream") "anthropic stream accept";
  print_endline "test_anthropic_adapter passed"

let test_gemini_adapter () =
  let captured = ref None in
  let transport http =
    captured := Some http;
    {
      Praxo_core.http_status = 200;
      http_body = "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hello\"},{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}";
    }
  in
  let config = {
    Praxo_core.gemini_base_url = "https://generativelanguage.googleapis.com/";
    gemini_model = "gemini-test";
    gemini_api_key = "gk";
    gemini_max_output_tokens = 0;
    gemini_tool_choice = Some "auto";
  } in
  let request = Praxo_core.request_make
    [Praxo_core.text_message "system" "be brief"; Praxo_core.text_message "user" "hi"]
    [Praxo_core.tool_spec_make "echo" "Echo"] in
  let response = Praxo_core.gemini_generate config transport request in
  check (response.Praxo_core.response_message.Praxo_core.message_content = "hello") "gemini content";
  check (response.Praxo_core.response_usage.Praxo_core.input_tokens = 3) "gemini usage";
  (match response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] -> check (call.Praxo_core.invocation_name = "echo") "gemini call name"
   | _ -> fail "gemini call count");
  let http = match !captured with Some value -> value | None -> fail "gemini transport" in
  check (Praxo_core.ends_with ":generateContent" http.Praxo_core.http_url) "gemini url";
  check (List.assoc_opt "x-goog-api-key" http.Praxo_core.http_headers = Some "gk") "gemini key";
  let payload = Praxo_core.parse_json http.Praxo_core.http_payload in
  check (List.length (array_field "parts" (match field "system_instruction" payload with Some value -> value | None -> fail "gemini system")) = 1) "gemini system";
  let block_request = Praxo_core.request_make
    [{ (Praxo_core.text_message "user" "") with
       Praxo_core.message_blocks = [Praxo_core.content_block_make "text" (Some "block text")] }] [] in
  let block_payload =
    Praxo_core.parse_json (Praxo_core.gemini_request config block_request).Praxo_core.http_payload in
  let block_parts =
    match array_field "contents" block_payload with
    | message :: _ -> array_field "parts" message
    | [] -> fail "gemini block contents" in
  check (List.exists (fun part -> string_field "text" part = "block text") block_parts)
    "gemini content block";
  let history_request = Praxo_core.request_make [
    Praxo_core.assistant_message "" [
      Praxo_core.tool_invocation_make "call-1" "echo" (Praxo_core.Object [])
    ];
    Praxo_core.tool_message "ok" "call-1";
  ] [] in
  let history_payload =
    Praxo_core.parse_json (Praxo_core.gemini_request config history_request).Praxo_core.http_payload in
  let response_name =
    match array_field "contents" history_payload with
    | _assistant :: tool_message :: _ ->
        let parts = array_field "parts" tool_message in
        (match parts with
         | part :: _ ->
             (match field "functionResponse" part with
              | Some response -> string_field "name" response
              | None -> fail "gemini function response")
         | [] -> fail "gemini function response parts")
    | _ -> fail "gemini tool history" in
  check (response_name = "echo") "gemini function response name";

  let stream_events = [
    {|data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]} |};
    {|data: {"candidates":[{"content":{"parts":[{"text":"llo"},{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}} |};
  ] in
  let captured_stream = ref None in
  let stream_transport http =
    captured_stream := Some http;
    { Praxo_core.http_status = 200; http_body = String.concat "\n\n" stream_events }
  in
  let deltas = ref [] in
  let stream_response =
    Praxo_core.gemini_generate_stream config stream_transport request
      (fun delta -> deltas := !deltas @ [delta])
  in
  check (!deltas = ["he"; "llo"]) "gemini stream deltas";
  check (stream_response.Praxo_core.response_message.Praxo_core.message_content = "hello") "gemini stream content";
  check (stream_response.Praxo_core.response_usage.Praxo_core.input_tokens = 4 &&
         stream_response.Praxo_core.response_usage.Praxo_core.output_tokens = 2)
    "gemini stream usage";
  (match stream_response.Praxo_core.response_message.Praxo_core.message_calls with
   | [call] -> check (call.Praxo_core.invocation_name = "echo") "gemini stream call"
   | _ -> fail "gemini stream call count");
  let stream_http = match !captured_stream with Some value -> value | None -> fail "gemini stream transport" in
  check (Praxo_core.ends_with ":streamGenerateContent?alt=sse" stream_http.Praxo_core.http_url) "gemini stream url";
  print_endline "test_gemini_adapter passed"

let test_plugin_process fixture =
  Unix.putenv "PRAXO_TEST_PARENT_ONLY" "parent";
  let config = Praxo_core.plugin_process_config_make "com.example.echo" fixture
    [] "" in
  let host = Praxo_core.start_plugin_process config in
  check (Praxo_core.invoke_plugin_process host "tool.provider" "echo" "{\"text\":\"hi\"}" =
    "{\"text\":\"hi\"}") "plugin process echo";
  check (Praxo_core.invoke_plugin_process host "tool.provider" "env_has_parent" "" = "")
    "plugin process default environment isolated";
  check (Praxo_core.invoke_plugin_process host "tool.provider" "token_present" "" <> "")
    "plugin process token environment present";
  Unix.putenv "PRAXO_TEST_PARENT_ONLY" "";
  (try
     ignore (Praxo_core.invoke_plugin_process host "tool.provider" "denied" "");
     fail "plugin process denied"
   with Praxo_core.Core_error (code, _) ->
     check (code = "CAPABILITY_DENIED") "plugin process denied");
  (try
     ignore (Praxo_core.invoke_plugin_process host "tool.provider" "block" "");
     fail "plugin process timeout"
   with Praxo_core.Core_error (code, _) ->
      check (code = "TIMEOUT") "plugin process timeout");
  (try
     ignore (Praxo_core.invoke_plugin_process host "tool.provider" "echo" "");
     fail "plugin process inactive after timeout"
   with Praxo_core.Core_error (code, _) ->
     check (code = "NOT_ACTIVE") "plugin process inactive after timeout");
  Praxo_core.stop_plugin_process host;
  print_endline "test_plugin_process passed"
let test_harmovela () =
  let requests = ref [] in
  let transport request =
    requests := !requests @ [request];
    { Praxo_core.http_status = 201; http_body = "" }
  in
  let config = Praxo_core.harmovela_config
    "http://harmovela.test/aep/api/" transport
    (fun () -> 1794294000000000000) in
  let event = Praxo_core.event_make "tool.call" "s1" (Some "run-123")
    (Praxo_core.Object [("name", Praxo_core.String "echo")]) in
  Praxo_core.harmovela_emit config event;
  let request = List.hd !requests in
  check (request.Praxo_core.http_method = "POST") "harmovela method";
  check (request.Praxo_core.http_url = "http://harmovela.test/aep/api/events")
    "harmovela path";
  check (List.assoc_opt "content-type" request.Praxo_core.http_headers =
    Some "application/json") "harmovela content type";
  let envelope = Praxo_core.parse_json request.Praxo_core.http_payload in
  check (string_field "spec_version" envelope = "0.2") "harmovela spec";
  check (string_field "id" envelope = "run-123-1794294000000000000") "harmovela id";
  check (string_field "type" envelope = "tool.call") "harmovela type";
  check (string_field "source" envelope = "praxo-core") "harmovela source";
  check (string_field "created_at" envelope = "2026-11-10T07:00:00.000000000Z")
    "harmovela created at";
  let payload = match field "payload" envelope with
    | Some value -> value
    | None -> fail "harmovela payload" in
  check (string_field "name" payload = "echo") "harmovela payload data";
  check (string_field "session_id" payload = "s1") "harmovela payload session";
  check (string_field "run_id" payload = "run-123") "harmovela payload run";

  let custom_requests = ref [] in
  let custom_transport request =
    custom_requests := !custom_requests @ [request];
    { Praxo_core.http_status = 204; http_body = "" }
  in
  let custom = { (Praxo_core.harmovela_config
      "http://harmovela.test" custom_transport
      (fun () -> 1794294000000000000)) with
    Praxo_core.harmovela_source = "custom";
    Praxo_core.harmovela_spec_version = "0.3";
  } in
  let merged = Praxo_core.event_make "tool.call" "s1" None
    (Praxo_core.Object [
      ("name", Praxo_core.String "echo");
      ("session_id", Praxo_core.String "event-side");
      ("run_id", Praxo_core.String "old");
    ]) in
  Praxo_core.harmovela_emit custom merged;
  let custom_envelope =
    Praxo_core.parse_json (List.hd !custom_requests).Praxo_core.http_payload in
  check (string_field "source" custom_envelope = "custom") "harmovela custom source";
  check (string_field "spec_version" custom_envelope = "0.3")
    "harmovela custom spec";
  check (Praxo_core.starts_with "s1-" (string_field "id" custom_envelope))
    "harmovela session prefix";
  let custom_payload = match field "payload" custom_envelope with
    | Some value -> value
    | None -> fail "harmovela custom payload" in
  check (string_field "session_id" custom_payload = "s1")
    "harmovela session override";
  check (string_field "run_id" custom_payload = "old")
    "harmovela data run retained";

  List.iter (fun status ->
    let accepted = Praxo_core.harmovela_config "http://harmovela.test"
      (fun _ -> { Praxo_core.http_status = status; http_body = "" })
      (fun () -> 1) in
    Praxo_core.harmovela_emit accepted event) [200; 201; 204; 299];

  let failing = Praxo_core.harmovela_config "http://harmovela.test"
    (fun _ -> {
      Praxo_core.http_status = 503;
      http_body = String.concat "" (List.init 100 (fun _ -> "service down "));
    })
    (fun () -> 1) in
  (try
     Praxo_core.harmovela_emit failing event;
     fail "harmovela non-2xx accepted"
   with Praxo_core.Core_error (code, message) ->
     check (code = "HARMOVELA_HTTP") "harmovela error code";
     check (Praxo_core.starts_with "harmovela: HTTP 503: service down" message)
       "harmovela error status and body";
     check (String.length message <= 600) "harmovela error bounded");

  let missing = Praxo_core.harmovela_config "" (fun _ -> fail "harmovela transport")
    (fun () -> 1) in
  check_code "HARMOVELA_URL" (fun () -> Praxo_core.harmovela_emit missing event);
  print_endline "test_harmovela passed"

let test_kelivela_adapter () =
  let requests = ref [] in
  let closed = ref false in
  let transport request =
    requests := !requests @ [request];
    let url = request.Praxo_core.http_url in
    let method_name = request.Praxo_core.http_method in
    if method_name = "POST" && Praxo_core.ends_with "/sandbox/v1/sandboxes" url then
      { Praxo_core.http_status = 201;
        http_body = "{\"id\":\"sbx-1\",\"state\":\"creating\"}" }
    else if method_name = "GET" &&
            Praxo_core.ends_with "/sandbox/v1/sandboxes/sbx-1" url then
      { Praxo_core.http_status = 200;
        http_body =
          if !closed then "{\"id\":\"sbx-1\",\"state\":\"closed\"}"
          else "{\"id\":\"sbx-1\",\"state\":\"ready\"}" }
    else if method_name = "PUT" &&
            Praxo_core.ends_with "/files?path=a.txt" url then
      { Praxo_core.http_status = 200;
        http_body =
          "{\"path\":\"a.txt\",\"name\":\"a.txt\",\"size\":5,\"version\":\"1\"}" }
    else if method_name = "GET" &&
            Praxo_core.ends_with "/files?path=a.txt" url then
      { Praxo_core.http_status = 200;
        http_body = "{\"path\":\"a.txt\",\"contentBase64\":\"aGVsbG8=\"}" }
    else if method_name = "GET" &&
            Praxo_core.ends_with "/entries?path=" url then
      { Praxo_core.http_status = 200;
        http_body =
          "{\"entries\":[{\"path\":\"a.txt\",\"name\":\"a.txt\",\"size\":5,\"isDir\":false}]}" }
    else if method_name = "DELETE" &&
            Praxo_core.ends_with "/files?path=a.txt" url then
      { Praxo_core.http_status = 204; http_body = "" }
    else if method_name = "POST" &&
            Praxo_core.ends_with "/operations" url then
      { Praxo_core.http_status = 201;
        http_body = "{\"id\":\"op-1\",\"state\":\"queued\"}" }
    else if method_name = "GET" &&
            Praxo_core.ends_with "/operations/op-1" url then
      { Praxo_core.http_status = 200;
        http_body =
          "{\"id\":\"op-1\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"ok\",\"stderr\":\"\"}" }
    else if method_name = "POST" &&
            Praxo_core.ends_with "/close" url then begin
      closed := true;
      { Praxo_core.http_status = 200;
        http_body = "{\"id\":\"sbx-1\",\"state\":\"closing\"}" }
    end else fail ("kelivela unexpected request " ^ method_name ^ " " ^ url)
  in
  let config = Praxo_kelivela.kelivela_config
    "https://kelivela.test" "token" "reference" "1" transport in
  let session = Praxo_kelivela.kelivela_open config "create-1" in
  check (Praxo_kelivela.kelivela_session_id session = "sbx-1") "kelivela session id";
  let tools = Praxo_kelivela.kelivela_tools session in
  check (List.length tools = 5) "kelivela tool count";
  let invoke name arguments =
    match Praxo_core.find_tool tools name with
    | Some tool -> tool.Praxo_core.tool_invoke arguments
    | None -> fail ("missing kelivela tool " ^ name)
  in
  let written = invoke "fs.write" (Praxo_core.Object [
    ("path", Praxo_core.String "a.txt");
    ("content", Praxo_core.String "hello");
  ]) in
  check (string_field "version" written = "1") "kelivela write";
  let read = invoke "fs.read" (Praxo_core.Object [("path", Praxo_core.String "a.txt")]) in
  check (string_field "content" read = "hello") "kelivela read";
  let listed = invoke "fs.list" (Praxo_core.Object []) in
  check (List.length (array_field "entries" listed) = 1) "kelivela list";
  let deleted = invoke "fs.delete" (Praxo_core.Object [
    ("path", Praxo_core.String "a.txt");
    ("recursive", Praxo_core.Bool false);
  ]) in
  check (string_field "status" deleted = "deleted") "kelivela delete";
  let executed = invoke "fs.execute" (Praxo_core.Object [
    ("command", Praxo_core.Array [
      Praxo_core.String "echo";
      Praxo_core.String "ok";
    ]);
  ]) in
  check (string_field "stdout" executed = "ok") "kelivela execute";
  let closed_sandbox = Praxo_kelivela.kelivela_close session in
  check (string_field "state" closed_sandbox = "closed") "kelivela close";
  let create_request = List.find (fun request ->
    request.Praxo_core.http_method = "POST" &&
    Praxo_core.ends_with "/sandboxes" request.Praxo_core.http_url) !requests in
  check (List.assoc_opt "Idempotency-Key" create_request.Praxo_core.http_headers =
    Some "create-1") "kelivela create key";
  check (List.assoc_opt "Authorization" create_request.Praxo_core.http_headers =
    Some "Bearer token") "kelivela authorization";
  let create_payload = Praxo_core.parse_json create_request.Praxo_core.http_payload in
  check (string_field "templateId" create_payload = "reference") "kelivela template";
  check (string_field "templateVersion" create_payload = "1") "kelivela template version";
  check (List.length (array_field "capabilities" create_payload) = 3)
    "kelivela capabilities";
  let requirements = match field "requirements" create_payload with
    | Some value -> value
    | None -> fail "kelivela requirements" in
  check (string_field "network" requirements = "deny") "kelivela network";
  let submit_request = List.find (fun request ->
    request.Praxo_core.http_method = "POST" &&
    Praxo_core.ends_with "/operations" request.Praxo_core.http_url) !requests in
  check (match List.assoc_opt "Idempotency-Key" submit_request.Praxo_core.http_headers with
    | Some value -> value <> ""
    | None -> false) "kelivela operation key";
  let close_request = List.find (fun request ->
    request.Praxo_core.http_method = "POST" &&
    Praxo_core.ends_with "/close" request.Praxo_core.http_url) !requests in
  check (match List.assoc_opt "Idempotency-Key" close_request.Praxo_core.http_headers with
    | Some value -> value <> ""
    | None -> false) "kelivela close key";
  let attach_requests = ref [] in
  let attach_transport request =
    attach_requests := !attach_requests @ [request];
    { Praxo_core.http_status = 200;
      http_body = "{\"id\":\"sbx-3\",\"state\":\"ready\"}" }
  in
  let attached = Praxo_kelivela.kelivela_attach
    (Praxo_kelivela.kelivela_config
       "https://kelivela.test" "token" "reference" "1" attach_transport)
    "sbx-3" in
  check (Praxo_kelivela.kelivela_session_id attached = "sbx-3") "kelivela attach";
  check (List.length !attach_requests = 1) "kelivela attach request";
  check (Praxo_core.ends_with "/sandboxes/sbx-3/attach"
    (List.hd !attach_requests).Praxo_core.http_url) "kelivela attach url";
  let denied_transport _ = {
    Praxo_core.http_status = 403;
    http_body = "{\"error\":{\"code\":\"PERMISSION_DENIED\",\"message\":\"denied\"}}";
  } in
  let denied = Praxo_kelivela.kelivela_config
    "https://kelivela.test" "token" "reference" "1" denied_transport in
  check_code "KELIVELA_PERMISSION_DENIED" (fun () ->
    ignore (Praxo_kelivela.kelivela_open denied "key"));
  let invalid = Praxo_kelivela.kelivela_config
    "http://example.com" "token" "reference" "1"
    (fun _ -> fail "kelivela invalid transport called") in
  check_code "KELIVELA_INVALID_CONFIG" (fun () ->
    ignore (Praxo_kelivela.kelivela_open invalid "key"));
  let detach_requests = ref [] in
  let detach_transport request =
    detach_requests := !detach_requests @ [request];
    if request.Praxo_core.http_method = "POST" &&
       Praxo_core.ends_with "/sandboxes" request.Praxo_core.http_url then
      { Praxo_core.http_status = 201;
        http_body = "{\"id\":\"sbx-2\",\"state\":\"ready\"}" }
    else
      { Praxo_core.http_status = 200;
        http_body = "{\"id\":\"sbx-2\",\"state\":\"ready\"}" }
  in
  let detach = {
    (Praxo_kelivela.kelivela_config
       "https://kelivela.test" "token" "reference" "1" detach_transport)
    with Praxo_kelivela.kelivela_cleanup = "detach";
  } in
  let detach_session = Praxo_kelivela.kelivela_open detach "create-2" in
  let before = List.length !detach_requests in
  ignore (Praxo_kelivela.kelivela_close detach_session);
  check (List.length !detach_requests = before)
    "kelivela detach does not close";
  print_endline "test_kelivela_adapter passed"
