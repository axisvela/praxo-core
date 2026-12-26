open Praxo_core
module J = Praxo_contract04_json

let max_portable_int = 2_147_483_647
let api_version = "praxo.config/v1"

let diag path code message =
  Praxo_contract04_diag.make ~path "schema" code message

let add out diagnostic = out := diagnostic :: !out

let is_portable_int value minimum =
  match value with
  | Number number ->
      classify_float number <> FP_nan &&
      classify_float number <> FP_infinite &&
      Float.is_integer number &&
      number >= float_of_int minimum &&
      number <= float_of_int max_portable_int
  | _ -> false

let non_empty_string = function
  | String text -> text <> ""
  | _ -> false

let is_digits text =
  text <> "" && String.for_all (fun ch -> ch >= '0' && ch <= '9') text

let is_semver_text text =
  match String.split_on_char '.' text with
  | [major; minor; patch] -> is_digits major && is_digits minor && is_digits patch
  | _ -> false

let lower_alnum_dash text ~first_letter ~first_lower =
  let length = String.length text in
  if length = 0 then false
  else
    let first = text.[0] in
    let first_ok =
      if first_letter then first >= 'a' && first <= 'z'
      else if first_lower then
        (first >= 'a' && first <= 'z') || (first >= '0' && first <= '9')
      else true
    in
    first_ok &&
    String.for_all
      (fun ch ->
        (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch = '-')
      text

let versioned_id text extension_id =
  let parts = String.split_on_char '.' text in
  let count = List.length parts in
  let minimum = if extension_id then 3 else 2 in
  if count < minimum then false
  else
    let last = List.nth parts (count - 1) in
    let last_ok =
      String.length last >= 2 && last.[0] = 'v' &&
      is_digits (String.sub last 1 (String.length last - 1))
    in
    last_ok &&
    lower_alnum_dash (List.hd parts) ~first_letter:true ~first_lower:false &&
    let middle = List.filteri (fun index _ -> index >= 1 && index < count - 1) parts in
    List.for_all
      (fun part -> lower_alnum_dash part ~first_letter:false ~first_lower:true)
      middle

let env_name text =
  let length = String.length text in
  if length = 0 then false
  else
    let first = text.[0] in
    ((first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z') || first = '_') &&
    String.for_all
      (fun ch ->
        (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
        (ch >= '0' && ch <= '9') || ch = '_')
      text

let requirement_id text =
  let length = String.length text in
  if length = 0 then false
  else
    let first = text.[0] in
    ((first >= 'a' && first <= 'z') || (first >= '0' && first <= '9')) &&
    String.for_all
      (fun ch ->
        (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
        ch = '.' || ch = '-')
      text

let starts_with prefix text = String.starts_with ~prefix text

let valid_http_base_url value =
  let rest =
    if starts_with "http://" value then String.sub value 7 (String.length value - 7)
    else if starts_with "https://" value then String.sub value 8 (String.length value - 8)
    else ""
  in
  let has_scheme = starts_with "http://" value || starts_with "https://" value in
  has_scheme &&
  String.for_all (fun ch -> Char.code ch > 0x20 && Char.code ch <> 0x7f) value &&
  let end_index = ref (String.length rest) in
  let stopped = ref false in
  String.iteri (fun index ch ->
    if not !stopped && (ch = '/' || ch = '?' || ch = '#') then begin
      end_index := index;
      stopped := true
    end) rest;
  !end_index > 0

let unique_non_empty_strings value =
  match value with
  | Array items when items <> [] ->
      let seen = Hashtbl.create 8 in
      List.for_all (function
        | String text when text <> "" && not (Hashtbl.mem seen text) ->
            Hashtbl.add seen text (); true
        | _ -> false) items
  | _ -> false

let check_keys obj allowed required path out =
  List.iter (fun key ->
    if J.field key obj = None then
      add out (diag (path @ [key]) "CONFIG_SCHEMA_INVALID" "required field is missing")
  ) required;
  List.iter (fun (key, _) ->
    if not (List.mem key allowed) then
      add out (diag (path @ [key]) "CONFIG_SCHEMA_INVALID" "unknown field")
  ) (J.object_fields obj)

let check_model model out =
  let path = ["agent"; "model"] in
  if not (J.is_object model) then
    add out (diag path "CONFIG_SCHEMA_INVALID" "model must be an object")
  else begin
    check_keys model ["adapter"; "model"; "baseUrl"; "credentials"; "timeoutMs"]
      ["adapter"; "model"] path out;
    List.iter (fun field ->
      match J.field field model with
      | Some value when non_empty_string value -> ()
      | _ ->
          add out (diag (path @ [field]) "CONFIG_SCHEMA_INVALID"
            (field ^ " must be a non-empty string"))) ["adapter"; "model"];
    (match J.field "baseUrl" model with
     | Some (String base) when valid_http_base_url base -> ()
     | Some _ -> add out (diag (path @ ["baseUrl"]) "CONFIG_SCHEMA_INVALID"
         "baseUrl must be an HTTP(S) URI")
     | None -> ());
    (match J.field "credentials" model with
     | None -> ()
     | Some credentials ->
         let cred_path = path @ ["credentials"] in
         if not (J.is_object credentials) then
           add out (diag cred_path "CONFIG_SCHEMA_INVALID" "credentials must be an object")
         else begin
           check_keys credentials ["apiKeyEnv"] ["apiKeyEnv"] cred_path out;
           match J.field "apiKeyEnv" credentials with
           | Some (String env) when env_name env -> ()
           | _ -> add out (diag (cred_path @ ["apiKeyEnv"]) "CONFIG_SCHEMA_INVALID"
               "apiKeyEnv must be an environment variable name")
         end);
    (match J.field "timeoutMs" model with
     | Some value when is_portable_int value 1 -> ()
     | Some _ -> add out (diag (path @ ["timeoutMs"]) "CONFIG_SCHEMA_INVALID"
         "timeoutMs is outside the portable range")
     | None -> ())
  end

let check_policy policy path out =
  if not (J.is_object policy) then
    add out (diag path "CONFIG_SCHEMA_INVALID" "policy must be an object")
  else begin
    check_keys policy ["mode"; "binding"] ["mode"] path out;
    let mode = J.string_field "mode" policy in
    let is_required = mode = Some "required" in
    let is_none = mode = Some "none" in
    if not (is_required || is_none) then
      add out (diag (path @ ["mode"]) "CONFIG_SCHEMA_INVALID" "unsupported policy mode");
    (match J.field "binding" policy with
     | Some value when not (non_empty_string value) ->
         add out (diag (path @ ["binding"]) "CONFIG_SCHEMA_INVALID"
           "binding must be a non-empty string")
     | _ -> ());
    if is_required && J.field "binding" policy = None then
      add out (diag (path @ ["binding"]) "CONFIG_SCHEMA_INVALID"
        "required policy needs a binding")
    else if not is_required && J.field "binding" policy <> None then
      add out (diag (path @ ["binding"]) "CONFIG_SCHEMA_INVALID"
        "binding is not permitted for this policy mode")
  end

let check_tool_scope scope_node path out =
  if not (J.is_object scope_node) then
    add out (diag path "CONFIG_SCHEMA_INVALID" "toolScope must be an object")
  else begin
    check_keys scope_node ["mode"; "names"] ["mode"] path out;
    let mode = match J.string_field "mode" scope_node with Some text -> text | None -> "" in
    let known = mode = "none" || mode = "named" || mode = "all-registered" in
    if not known then
      add out (diag (path @ ["mode"]) "CONFIG_SCHEMA_INVALID" "unsupported tool scope mode");
    (match J.field "names" scope_node with
     | Some names when not (unique_non_empty_strings names) ->
         add out (diag (path @ ["names"]) "CONFIG_SCHEMA_INVALID"
           "names must be a non-empty unique string array")
     | _ -> ());
    if mode = "named" && J.field "names" scope_node = None then
      add out (diag (path @ ["names"]) "CONFIG_SCHEMA_INVALID" "named scope requires names")
    else if mode <> "named" && J.field "names" scope_node <> None then
      add out (diag (path @ ["names"]) "CONFIG_SCHEMA_INVALID"
        "names are not permitted for this scope mode")
  end

let check_tools tools out =
  let path = ["agent"; "tools"] in
  match tools with
  | Array items ->
      List.iteri (fun index tool ->
        let entry_path = path @ [string_of_int index] in
        if not (J.is_object tool) then
          add out (diag entry_path "CONFIG_SCHEMA_INVALID" "tool entry must be an object")
        else begin
          check_keys tool ["name"; "binding"] ["name"; "binding"] entry_path out;
          List.iter (fun field ->
            match J.field field tool with
            | Some value when non_empty_string value -> ()
            | _ -> add out (diag (entry_path @ [field]) "CONFIG_SCHEMA_INVALID"
                (field ^ " must be a non-empty string"))) ["name"; "binding"]
        end) items
  | _ -> add out (diag path "CONFIG_SCHEMA_INVALID" "tools must be an array")

let check_governance governance out =
  let path = ["agent"; "governance"] in
  if not (J.is_object governance) then
    add out (diag path "CONFIG_SCHEMA_INVALID" "governance must be an object")
  else begin
    check_keys governance ["policy"; "toolScope"] ["toolScope"] path out;
    (match J.field "policy" governance with
     | Some policy -> check_policy policy (path @ ["policy"]) out
     | None -> ());
    match J.field "toolScope" governance with
    | Some scope_node -> check_tool_scope scope_node (path @ ["toolScope"]) out
    | None -> ()
  end

let check_agent agent out =
  let path = ["agent"] in
  if not (J.is_object agent) then
    add out (diag path "CONFIG_SCHEMA_INVALID" "agent must be an object")
  else begin
    check_keys agent ["model"; "governance"; "tools"; "limits"; "requirements"]
      ["model"; "governance"] path out;
    (match J.field "model" agent with Some model -> check_model model out | None -> ());
    (match J.field "governance" agent with
     | Some governance -> check_governance governance out | None -> ());
    (match J.field "tools" agent with Some tools -> check_tools tools out | None -> ());
    (match J.field "limits" agent with
     | Some limits ->
         let limit_path = path @ ["limits"] in
         if not (J.is_object limits) then
           add out (diag limit_path "CONFIG_SCHEMA_INVALID" "limits must be an object")
         else begin
           check_keys limits ["maxSteps"] [] limit_path out;
           match J.field "maxSteps" limits with
           | Some value when is_portable_int value 1 -> ()
           | Some _ -> add out (diag (limit_path @ ["maxSteps"]) "CONFIG_SCHEMA_INVALID"
               "maxSteps is outside the portable range")
           | None -> ()
         end
     | None -> ());
    (match J.field "requirements" agent with
     | Some requirements ->
         let req_path = path @ ["requirements"] in
         begin match requirements with
         | Array items ->
             let seen = Hashtbl.create 8 in
             List.iteri (fun index item ->
               let duplicate = match item with
                 | String text when Hashtbl.mem seen text -> true
                 | String text -> Hashtbl.add seen text (); false
                 | _ -> false
               in
               if duplicate then
                 add out (diag (req_path @ [string_of_int index]) "CONFIG_SCHEMA_INVALID"
                   "invalid capability identifier")
               else match item with
                 | String text when requirement_id text -> ()
                 | _ -> add out (diag (req_path @ [string_of_int index]) "CONFIG_SCHEMA_INVALID"
                     "invalid capability identifier")
             ) items
         | _ -> add out (diag req_path "CONFIG_SCHEMA_INVALID" "requirements must be an array")
         end
     | None -> ())
  end

let check_extensions extensions out =
  let path = ["extensions"] in
  match extensions with
  | Array items ->
      List.iteri (fun index item ->
        let entry_path = path @ [string_of_int index] in
        if not (J.is_object item) then
          add out (diag entry_path "CONFIG_SCHEMA_INVALID" "extension entry must be an object")
        else begin
          check_keys item ["id"; "required"; "config"] ["id"] entry_path out;
          (match J.string_field "id" item with
           | Some text when versioned_id text true -> ()
           | _ -> add out (diag (entry_path @ ["id"]) "CONFIG_SCHEMA_INVALID"
               "extension id must be a versioned stable identifier"));
          (match J.field "required" item with
           | Some (Bool _) -> ()
           | Some _ -> add out (diag (entry_path @ ["required"]) "CONFIG_SCHEMA_INVALID"
               "required must be a boolean")
           | None -> ());
          match J.field "config" item with
          | Some value when not (J.is_object value) ->
              add out (diag (entry_path @ ["config"]) "CONFIG_SCHEMA_INVALID"
                "extension config must be a JSON object")
          | _ -> ()
        end) items
  | _ -> add out (diag path "CONFIG_SCHEMA_INVALID" "extensions must be an array")

let check_mcp_servers servers out =
  let path = ["mcpServers"] in
  match servers with
  | Array items ->
      List.iteri (fun index item ->
        let entry_path = path @ [string_of_int index] in
        if not (J.is_object item) then
          add out (diag entry_path "CONFIG_SCHEMA_INVALID" "MCP server entry must be an object")
        else begin
          check_keys item ["id"; "transport"; "required"; "capabilities"; "binding"]
            ["id"; "transport"; "binding"] entry_path out;
          (match J.string_field "id" item with
           | Some text when versioned_id text false -> ()
           | _ -> add out (diag (entry_path @ ["id"]) "CONFIG_SCHEMA_INVALID"
               "invalid MCP server id"));
          (match J.string_field "transport" item with
           | Some "host-bound" -> ()
           | _ -> add out (diag (entry_path @ ["transport"]) "CONFIG_SCHEMA_INVALID"
               "transport must be host-bound"));
          (match J.field "required" item with
           | Some (Bool _) -> ()
           | Some _ -> add out (diag (entry_path @ ["required"]) "CONFIG_SCHEMA_INVALID"
               "required must be a boolean")
           | None -> ());
          (match J.field "binding" item with
           | Some value when non_empty_string value -> ()
           | _ -> add out (diag (entry_path @ ["binding"]) "CONFIG_SCHEMA_INVALID"
               "binding must be a non-empty string"));
          match J.field "capabilities" item with
          | None -> ()
          | Some (Array caps) ->
              let seen = Hashtbl.create 4 in
              let valid = ref true in
              List.iter (function
                | String capability
                  when (capability = "tools.list" || capability = "tools.call" ||
                        capability = "tools.read") && not (Hashtbl.mem seen capability) ->
                    Hashtbl.add seen capability ()
                | _ -> valid := false) caps;
              if not !valid then
                add out (diag (entry_path @ ["capabilities"]) "CONFIG_SCHEMA_INVALID"
                  "unsupported or duplicate MCP capability")
          | Some _ -> add out (diag (entry_path @ ["capabilities"]) "CONFIG_SCHEMA_INVALID"
              "unsupported or duplicate MCP capability")
        end) items
  | _ -> add out (diag path "CONFIG_SCHEMA_INVALID" "mcpServers must be an array")

let schema_diagnostics document =
  let out = ref [] in
  if not (J.is_object document) then begin
    add out (diag [] "CONFIG_SCHEMA_INVALID" "configuration must be an object");
    List.rev !out
  end else begin
    check_keys document ["apiVersion"; "contractVersion"; "agent"; "extensions"; "mcpServers"]
      ["apiVersion"; "contractVersion"; "agent"] [] out;
    (match J.string_field "apiVersion" document with
     | Some text when text = api_version -> ()
     | _ -> add out (diag ["apiVersion"] "CONFIG_SCHEMA_INVALID" "unsupported apiVersion"));
    (match J.string_field "contractVersion" document with
     | Some text when is_semver_text text -> ()
     | _ -> add out (diag ["contractVersion"] "CONFIG_SCHEMA_INVALID"
         "contractVersion must be a semantic version string"));
    (match J.field "agent" document with Some agent -> check_agent agent out | None -> ());
    (match J.field "extensions" document with
     | Some extensions -> check_extensions extensions out | None -> ());
    (match J.field "mcpServers" document with
     | Some servers -> check_mcp_servers servers out | None -> ());
    List.rev !out
  end
