open Praxo_core

type kelivela_config = {
  kelivela_endpoint : string;
  kelivela_token : string;
  kelivela_template_id : string;
  kelivela_template_version : string;
  kelivela_ttl_seconds : int;
  kelivela_capabilities : string list;
  kelivela_network : string;
  kelivela_isolation : string;
  kelivela_cleanup : string;
  kelivela_transport : transport;
  kelivela_key : unit -> string;
}

type kelivela_session = {
  kelivela_session_config : kelivela_config;
  kelivela_sandbox : json;
  kelivela_sandbox_id : string;
}

let kelivela_field name = function
  | Object fields ->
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

let kelivela_string name value =
  match kelivela_field name value with Some (String text) -> text | _ -> ""

let kelivela_int name value default =
  match kelivela_field name value with
  | Some (Number number) -> int_of_float number
  | _ -> default

let kelivela_trim_slashes text =
  let rec trim value =
    let length = String.length value in
    if length > 0 && value.[length - 1] = '/' then
      trim (String.sub value 0 (length - 1))
    else value
  in
  trim text

let kelivela_loopback endpoint =
  let host_after prefix =
    let rest = String.sub endpoint (String.length prefix)
        (String.length endpoint - String.length prefix) in
    let rec cut index =
      if index >= String.length rest || rest.[index] = ':' || rest.[index] = '/'
      then index else cut (index + 1)
    in
    String.sub rest 0 (cut 0)
  in
  let numeric host =
    host <> "" &&
    String.for_all (fun c -> (c >= '0' && c <= '9') || c = '.') host
  in
  (starts_with "http://127." endpoint && numeric (host_after "http://127.")) ||
  endpoint = "http://localhost" || starts_with "http://localhost:" endpoint ||
  starts_with "http://localhost/" endpoint || endpoint = "http://[::1]" ||
  starts_with "http://[::1]:" endpoint || starts_with "http://[::1]/" endpoint

let kelivela_validate config =
  let endpoint = config.kelivela_endpoint in
  if not (starts_with "https://" endpoint || kelivela_loopback endpoint) then
    raise_core "KELIVELA_INVALID_CONFIG"
      "kelivela: endpoint must use https or loopback http";
  if config.kelivela_token = "" then
    raise_core "KELIVELA_INVALID_CONFIG" "kelivela: token is required";
  if config.kelivela_template_id = "" || config.kelivela_template_version = "" then
    raise_core "KELIVELA_INVALID_CONFIG"
      "kelivela: template id and version are required";
  if config.kelivela_ttl_seconds <= 0 || config.kelivela_ttl_seconds > 86400 then
    raise_core "KELIVELA_INVALID_CONFIG"
      "kelivela: ttl must be within (0, 86400]";
  if config.kelivela_cleanup <> "destroy" && config.kelivela_cleanup <> "detach" then
    raise_core "KELIVELA_INVALID_CONFIG"
      "kelivela: cleanup must be destroy or detach";
  if config.kelivela_capabilities = [] then
    raise_core "KELIVELA_INVALID_CONFIG"
      "kelivela: at least one capability is required"

let kelivela_key_sequence = ref 0

let kelivela_config endpoint token template_id template_version transport =
  {
    kelivela_endpoint = endpoint;
    kelivela_token = token;
    kelivela_template_id = template_id;
    kelivela_template_version = template_version;
    kelivela_ttl_seconds = 60;
    kelivela_capabilities = ["files.read"; "files.write"; "commands.execute"];
    kelivela_network = "deny";
    kelivela_isolation = "none";
    kelivela_cleanup = "destroy";
    kelivela_transport = transport;
    kelivela_key = (fun () ->
      incr kelivela_key_sequence;
      Printf.sprintf "%.0f-%d" (Unix.gettimeofday () *. 1000000.)
        !kelivela_key_sequence);
  }

let kelivela_escape text =
  let hex = "0123456789ABCDEF" in
  let buffer = Buffer.create (String.length text) in
  String.iter (fun character ->
    let code = Char.code character in
    let unreserved =
      (code >= Char.code 'A' && code <= Char.code 'Z') ||
      (code >= Char.code 'a' && code <= Char.code 'z') ||
      (code >= Char.code '0' && code <= Char.code '9') ||
      character = '-' || character = '_' || character = '.' || character = '~'
    in
    if unreserved then Buffer.add_char buffer character
    else begin
      Buffer.add_char buffer '%';
      Buffer.add_char buffer hex.[code lsr 4];
      Buffer.add_char buffer hex.[code land 0x0f]
    end) text;
  Buffer.contents buffer

let kelivela_base64_alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

let kelivela_base64_encode data =
  let length = String.length data in
  let buffer = Buffer.create ((length + 2) / 3 * 4) in
  let rec loop index =
    if index < length then begin
      let first = Char.code data.[index] in
      let second = if index + 1 < length then Char.code data.[index + 1] else 0 in
      let third = if index + 2 < length then Char.code data.[index + 2] else 0 in
      Buffer.add_char buffer kelivela_base64_alphabet.[first lsr 2];
      Buffer.add_char buffer kelivela_base64_alphabet.[((first land 0x03) lsl 4) lor (second lsr 4)];
      if index + 1 < length then
        Buffer.add_char buffer kelivela_base64_alphabet.[((second land 0x0f) lsl 2) lor (third lsr 6)]
      else Buffer.add_char buffer '=';
      if index + 2 < length then
        Buffer.add_char buffer kelivela_base64_alphabet.[third land 0x3f]
      else Buffer.add_char buffer '=';
      loop (index + 3)
    end
  in
  loop 0;
  Buffer.contents buffer

let kelivela_base64_value character =
  let code = Char.code character in
  if code >= Char.code 'A' && code <= Char.code 'Z' then code - Char.code 'A'
  else if code >= Char.code 'a' && code <= Char.code 'z' then code - Char.code 'a' + 26
  else if code >= Char.code '0' && code <= Char.code '9' then code - Char.code '0' + 52
  else if character = '+' then 62
  else if character = '/' then 63
  else -1

let kelivela_base64_decode text =
  let buffer = Buffer.create (String.length text * 3 / 4) in
  let accumulator = ref 0 in
  let bits = ref 0 in
  String.iter (fun character ->
    let value = kelivela_base64_value character in
    if value >= 0 then begin
      accumulator := (!accumulator lsl 6) lor value;
      bits := !bits + 6;
      if !bits >= 8 then begin
        bits := !bits - 8;
        Buffer.add_char buffer (Char.chr ((!accumulator lsr !bits) land 0xff))
      end
    end else if character = '=' || character = ' ' || character = '\t' ||
                character = '\n' || character = '\r' then ()
    else raise_core "KELIVELA_RESPONSE" "kelivela: invalid base64 content") text;
  Buffer.contents buffer

let kelivela_error_code code =
  match code with
  | "" -> "KELIVELA_HTTP"
  | "NOT_FOUND" -> "KELIVELA_NOT_FOUND"
  | "PERMISSION_DENIED" -> "KELIVELA_PERMISSION_DENIED"
  | "DEADLINE_EXCEEDED" -> "KELIVELA_DEADLINE_EXCEEDED"
  | "CONFLICT" -> "KELIVELA_CONFLICT"
  | "UNAUTHENTICATED" -> "KELIVELA_UNAUTHENTICATED"
  | "INVALID_ARGUMENT" -> "KELIVELA_INVALID_ARGUMENT"
  | _ -> "KELIVELA_ERROR"

let kelivela_error_message status body =
  let parsed = try Some (parse_json body) with Json_error _ -> None in
  let field name =
    match parsed with
    | Some value ->
        begin match field_object "error" value with
        | Some error -> kelivela_string name error
        | None -> ""
        end
    | None -> ""
  in
  let code = field "code" in
  let message = field "message" in
  let detail =
    if code = "" then Printf.sprintf "kelivela: HTTP %d" status
    else Printf.sprintf "kelivela: %s: %s" code
      (if message = "" then "request failed" else message)
  in
  (kelivela_error_code code, detail)

let kelivela_url config path =
  kelivela_trim_slashes config.kelivela_endpoint ^ "/sandbox/v1" ^ path

let kelivela_request config ?key ?body method_name path =
  let headers = ref [("Authorization", "Bearer " ^ config.kelivela_token)] in
  let payload =
    match body with
    | Some value ->
        headers := ("Content-Type", "application/json") :: !headers;
        encode_json value
    | None -> ""
  in
  (match key with
   | Some value when value <> "" ->
       headers := ("Idempotency-Key", value) :: !headers
   | _ -> ());
  let response = config.kelivela_transport {
    http_method = method_name;
    http_url = kelivela_url config path;
    http_headers = !headers;
    http_payload = payload;
  } in
  if response.http_status < 200 || response.http_status >= 300 then begin
    let code, detail = kelivela_error_message response.http_status response.http_body in
    raise_core code detail
  end;
  if String.trim response.http_body = "" then Object []
  else
    try parse_json response.http_body
    with Json_error message ->
      raise_core "KELIVELA_RESPONSE" ("kelivela: invalid response: " ^ message)

let kelivela_sandbox_state sandbox = kelivela_string "state" sandbox

let kelivela_wait_sandbox config id timeout closed =
  let deadline = Unix.gettimeofday () +. timeout in
  let rec loop () =
    let sandbox =
      kelivela_request config "GET" ("/sandboxes/" ^ kelivela_escape id)
    in
    let state = kelivela_sandbox_state sandbox in
    let terminal =
      if closed then
        state = "closed" || state = "failed" || state = "cleanup_unknown"
      else
        state = "ready" || state = "closed" || state = "failed" ||
        state = "cleanup_unknown"
    in
    if terminal then sandbox
    else if Unix.gettimeofday () >= deadline then
      raise_core "KELIVELA_TIMEOUT" "kelivela: timed out waiting for sandbox"
    else begin
      Unix.sleepf 0.05;
      loop ()
    end
  in
  loop ()

let kelivela_create_payload config =
  Object [
    ("templateId", String config.kelivela_template_id);
    ("templateVersion", String config.kelivela_template_version);
    ("ttlSeconds", Number (float_of_int config.kelivela_ttl_seconds));
    ("capabilities", Array (List.map (fun item -> String item)
      config.kelivela_capabilities));
    ("requirements", Object [
      ("network", String config.kelivela_network);
      ("isolation", String config.kelivela_isolation);
    ]);
  ]

let kelivela_open config key =
  kelivela_validate config;
  if key = "" then
    raise_core "KELIVELA_INVALID_ARGUMENT"
      "kelivela: idempotency key is required";
  let created =
    kelivela_request config ~key ~body:(kelivela_create_payload config)
      "POST" "/sandboxes"
  in
  let id = kelivela_string "id" created in
  if id = "" then
    raise_core "KELIVELA_RESPONSE"
      "kelivela: create response has no sandbox id";
  let sandbox = kelivela_wait_sandbox config id 30.0 false in
  let state = kelivela_sandbox_state sandbox in
  if state <> "ready" then
    raise_core "KELIVELA_UNAVAILABLE" ("kelivela: sandbox is " ^ state);
  {
    kelivela_session_config = config;
    kelivela_sandbox = sandbox;
    kelivela_sandbox_id = id;
  }

let kelivela_attach config sandbox_id =
  kelivela_validate config;
  if sandbox_id = "" then
    raise_core "KELIVELA_INVALID_ARGUMENT" "kelivela: sandbox id is required";
  let sandbox =
    kelivela_request config "POST"
      ("/sandboxes/" ^ kelivela_escape sandbox_id ^ "/attach")
  in
  let id =
    let value = kelivela_string "id" sandbox in
    if value = "" then sandbox_id else value
  in
  {
    kelivela_session_config = config;
    kelivela_sandbox = sandbox;
    kelivela_sandbox_id = id;
  }

let kelivela_session_id session = session.kelivela_sandbox_id

let kelivela_files_path session path =
  "/sandboxes/" ^ kelivela_escape session.kelivela_sandbox_id ^
  "/files?path=" ^ kelivela_escape path

let kelivela_read session path =
  let config = session.kelivela_session_config in
  let body = kelivela_request config "GET" (kelivela_files_path session path) in
  match kelivela_field "contentBase64" body with
  | Some (String encoded) -> kelivela_base64_decode encoded
  | _ -> raise_core "KELIVELA_RESPONSE"
      "kelivela: read response has no content"

let kelivela_write session path content =
  let body = Object [("contentBase64", String (kelivela_base64_encode content))] in
  kelivela_request session.kelivela_session_config ~body "PUT"
    (kelivela_files_path session path)

let kelivela_list session path =
  let config = session.kelivela_session_config in
  let body =
    kelivela_request config "GET"
      ("/sandboxes/" ^ kelivela_escape session.kelivela_sandbox_id ^
       "/entries?path=" ^ kelivela_escape path)
  in
  field_array "entries" body

let kelivela_delete session path recursive =
  let suffix = if recursive then "&recursive=true" else "" in
  ignore (kelivela_request session.kelivela_session_config "DELETE"
    (kelivela_files_path session path ^ suffix))

let kelivela_wait_operation config id timeout =
  let deadline = Unix.gettimeofday () +. timeout in
  let rec loop () =
    let operation =
      kelivela_request config "GET" ("/operations/" ^ kelivela_escape id)
    in
    let state = kelivela_string "state" operation in
    if state = "succeeded" || state = "failed" || state = "canceled" ||
       state = "outcome_unknown" then operation
    else if Unix.gettimeofday () >= deadline then
      raise_core "KELIVELA_TIMEOUT" "kelivela: timed out waiting for operation"
    else begin
      Unix.sleepf 0.05;
      loop ()
    end
  in
  loop ()

let kelivela_execute session argv cwd timeout_ms =
  if argv = [] then
    raise_core "KELIVELA_INVALID_ARGUMENT" "kelivela: argv is required";
  let fields = ref [
    ("kind", String "command");
    ("argv", Array (List.map (fun item -> String item) argv));
    ("timeoutMs", Number (float_of_int timeout_ms));
  ] in
  if cwd <> "" then fields := !fields @ [("dir", String cwd)];
  let config = session.kelivela_session_config in
  let operation =
    kelivela_request config ~key:(config.kelivela_key ())
      ~body:(Object !fields) "POST"
      ("/sandboxes/" ^ kelivela_escape session.kelivela_sandbox_id ^
       "/operations")
  in
  let id = kelivela_string "id" operation in
  if id = "" then
    raise_core "KELIVELA_RESPONSE"
      "kelivela: submit response has no operation id";
  let finished =
    kelivela_wait_operation config id
      (float_of_int (timeout_ms + 5000) /. 1000.)
  in
  let state = kelivela_string "state" finished in
  if state <> "succeeded" then begin
    let code = match field_object "error" finished with
      | Some error -> kelivela_string "code" error
      | None -> ""
    in
    let detail =
      if code = "" then "kelivela: operation ended " ^ state
      else Printf.sprintf "kelivela: operation ended %s (%s)" state code
    in
    raise_core "KELIVELA_OPERATION_FAILED" detail
  end;
  finished

let kelivela_close session =
  let config = session.kelivela_session_config in
  if config.kelivela_cleanup = "detach" then session.kelivela_sandbox
  else begin
    ignore (kelivela_request config ~key:(config.kelivela_key ()) "POST"
      ("/sandboxes/" ^ kelivela_escape session.kelivela_sandbox_id ^ "/close"));
    kelivela_wait_sandbox config session.kelivela_sandbox_id 30.0 true
  end

let kelivela_arg_string name arguments =
  match kelivela_field name arguments with
  | Some (String text) -> text
  | _ -> raise_core "KELIVELA_INVALID_ARGUMENT"
      (Printf.sprintf "kelivela: %s is required" name)

let kelivela_optional_string name arguments default =
  match kelivela_field name arguments with
  | Some (String text) -> text
  | _ -> default

let kelivela_arg_bool name arguments =
  match kelivela_field name arguments with
  | Some (Bool value) -> value
  | _ -> false

let kelivela_optional_int name arguments default =
  match kelivela_field name arguments with
  | Some (Number number) -> int_of_float number
  | _ -> default

let kelivela_arg_strings name arguments =
  match kelivela_field name arguments with
  | Some (Array items) ->
      List.map (function
        | String text -> text
        | _ -> raise_core "KELIVELA_INVALID_ARGUMENT"
            (Printf.sprintf "kelivela: %s must contain strings" name)) items
  | _ -> raise_core "KELIVELA_INVALID_ARGUMENT"
      (Printf.sprintf "kelivela: %s is required" name)

let kelivela_tools session =
  [
    tool_make "fs.read" "Read a UTF-8 file from the remote sandbox."
      (fun arguments ->
        let path = kelivela_arg_string "path" arguments in
        let data = kelivela_read session path in
        Object [
          ("path", String path);
          ("content", String data);
          ("bytes", Number (float_of_int (String.length data)));
        ]);
    tool_make "fs.write" "Write a UTF-8 file in the remote sandbox."
      (fun arguments ->
        let path = kelivela_arg_string "path" arguments in
        let content = kelivela_arg_string "content" arguments in
        kelivela_write session path content);
    tool_make "fs.list" "List files in a remote sandbox directory."
      (fun arguments ->
        let path = kelivela_optional_string "path" arguments "" in
        Object [("entries", Array (kelivela_list session path))]);
    tool_make "fs.delete" "Delete a file or directory in the remote sandbox."
      (fun arguments ->
        let path = kelivela_arg_string "path" arguments in
        let recursive = kelivela_arg_bool "recursive" arguments in
        kelivela_delete session path recursive;
        Object [("path", String path); ("status", String "deleted")]);
    tool_make "fs.execute" "Execute a command in the remote sandbox."
      (fun arguments ->
        let argv =
          match kelivela_field "command" arguments with
          | Some (Array _) -> kelivela_arg_strings "command" arguments
          | _ -> kelivela_arg_strings "argv" arguments
        in
        let cwd = kelivela_optional_string "cwd" arguments "" in
        let timeout_ms = kelivela_optional_int "timeoutMs" arguments 30000 in
        let operation = kelivela_execute session argv cwd timeout_ms in
        Object [
          ("exitCode", Number (float_of_int (kelivela_int "exitCode" operation 0)));
          ("stdout", String (kelivela_string "stdout" operation));
          ("stderr", String (kelivela_string "stderr" operation));
        ]);
  ]
