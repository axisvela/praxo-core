open Praxo_core

type diagnostic = { stage : string; code : string; path : string }

type parsed = { root : json; diagnostics : diagnostic list }

let diag stage code path = { stage; code; path }

let contains text needle =
  let text_length = String.length text and needle_length = String.length needle in
  let rec loop index =
    if index + needle_length > text_length then false
    else if String.sub text index needle_length = needle then true
    else loop (index + 1)
  in
  needle_length = 0 || loop 0

let valid_utf8 text =
  let length = String.length text in
  let rec loop index =
    if index >= length then true
    else
      let first = Char.code text.[index] in
      if first < 0x80 then loop (index + 1)
      else
        let extra, minimum, initial =
          if first >= 0xc2 && first <= 0xdf then (1, 0x80, first land 0x1f)
          else if first >= 0xe0 && first <= 0xef then (2, 0x800, first land 0x0f)
          else if first >= 0xf0 && first <= 0xf4 then (3, 0x10000, first land 0x07)
          else (-1, 0, 0)
        in
        if extra < 0 || index + extra >= length then false
        else
          let valid = ref true and code = ref initial in
          for offset = 1 to extra do
            let byte = Char.code text.[index + offset] in
            if byte land 0xc0 <> 0x80 then valid := false;
            code := (!code lsl 6) lor (byte land 0x3f)
          done;
          if not !valid || !code < minimum || !code > 0x10ffff ||
             (!code >= 0xd800 && !code <= 0xdfff) then false
          else loop (index + extra + 1)
  in
  loop 0

let rec duplicate_keys = function
  | Object fields ->
      let seen = Hashtbl.create 8 in
      List.exists
        (fun (key, value) ->
          if Hashtbl.mem seen key then true
          else begin Hashtbl.add seen key (); duplicate_keys value end)
        fields
  | Array items -> List.exists duplicate_keys items
  | _ -> false

let parse_text text =
  if not (valid_utf8 text) then
    { root = Null; diagnostics = [diag "parse" "CONFIG_JSON_INVALID_UTF8" "config"] }
  else if String.length text > 1_048_576 then
    { root = Null; diagnostics = [diag "parse" "CONFIG_INPUT_TOO_LARGE" "config"] }
  else
    try
      let root = parse_json text in
      if duplicate_keys root then
        { root = Null; diagnostics = [diag "parse" "CONFIG_JSON_DUPLICATE_KEY" "config"] }
      else
        match root with
        | Object _ -> { root; diagnostics = [] }
        | _ -> { root = Null; diagnostics = [diag "parse" "CONFIG_JSON_NOT_OBJECT" "config"] }
    with Json_error message ->
      let code =
        if contains message "nesting" then "CONFIG_INPUT_TOO_DEEP"
        else if contains message "capacity" then "CONFIG_INPUT_TOO_LARGE"
        else if contains message "UTF-8" then "CONFIG_JSON_INVALID_UTF8"
        else if contains message "trailing" then "CONFIG_JSON_TRAILING"
        else "CONFIG_JSON_INVALID"
      in
      { root = Null; diagnostics = [diag "parse" code "config"] }

let field key = function
  | Object fields -> List.assoc_opt key fields
  | _ -> None

let text_at key value =
  match field key value with Some (String text) -> text | _ -> ""

let int_at key value =
  match field key value with
  | Some (Number number) when Float.floor number = number -> Some (int_of_float number)
  | _ -> None

let is_object = function Object _ -> true | _ -> false
let is_array = function Array _ -> true | _ -> false
let is_bool = function Bool _ -> true | _ -> false

let only_keys value allowed =
  match value with
  | Object fields -> List.for_all (fun (key, _) -> List.mem key allowed) fields
  | _ -> false

let is_semver text =
  match String.split_on_char '.' text with
  | [major; minor; patch] ->
      let digits value =
        value <> "" && String.for_all (fun ch -> ch >= '0' && ch <= '9') value
      in
      digits major && digits minor && digits patch
  | _ -> false

let valid_env_name text =
  let length = String.length text in
  if length = 0 then false
  else
    let first = text.[0] in
    let valid_first =
      (first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z') || first = '_'
    in
    valid_first &&
    String.for_all
      (fun ch ->
        (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
        (ch >= '0' && ch <= '9') || ch = '_')
      text

let valid_requirement text =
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

let is_binding_text text =
  text <> "" && not (contains text "://") &&
  not (String.length text > 0 && (text.[0] = '/' || text.[0] = '.'))

let extension_id text =
  match List.rev (String.split_on_char '.' text) with
  | last :: rest when String.length last >= 2 && last.[0] = 'v' ->
      let digits =
        let ok = ref true in
        for index = 1 to String.length last - 1 do
          if last.[index] < '0' || last.[index] > '9' then ok := false
        done;
        !ok
      in
      digits && rest <> [] &&
      List.for_all
        (fun part ->
          part <> "" &&
          let first = part.[0] in
          (first >= 'a' && first <= 'z' || first >= '0' && first <= '9') &&
          String.for_all
            (fun ch ->
              (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch = '-')
            part)
        rest
  | _ -> false

let schema_invalid errors path = errors := diag "schema" "CONFIG_SCHEMA_INVALID" path :: !errors

let check_model errors model =
  if not (only_keys model ["adapter"; "model"; "baseUrl"; "credentials"; "timeoutMs"]) then
    schema_invalid errors "agent.model"
  else begin
    if text_at "adapter" model = "" || text_at "model" model = "" then
      schema_invalid errors "agent.model";
    (match field "baseUrl" model with
     | Some (String url) ->
         if not (starts_with "http://" url) && not (starts_with "https://" url) then
           schema_invalid errors "agent.model.baseUrl"
     | Some _ -> schema_invalid errors "agent.model.baseUrl"
     | None -> ());
    (match field "credentials" model with
     | Some credentials ->
         if not (only_keys credentials ["apiKeyEnv"]) then
           schema_invalid errors "agent.model.credentials"
         else if not (valid_env_name (text_at "apiKeyEnv" credentials)) then
           schema_invalid errors "agent.model.credentials.apiKeyEnv"
     | None -> ());
    (match int_at "timeoutMs" model with
     | Some timeout when timeout >= 1 && timeout <= 2_147_483_647 -> ()
     | Some _ -> schema_invalid errors "agent.model.timeoutMs"
     | None ->
         if field "timeoutMs" model <> None then schema_invalid errors "agent.model.timeoutMs")
  end

let check_policy errors policy =
  if not (only_keys policy ["mode"; "binding"]) then
    schema_invalid errors "agent.governance.policy"
  else
    match text_at "mode" policy with
    | "required" ->
        if text_at "binding" policy = "" then
          schema_invalid errors "agent.governance.policy.binding"
    | "none" ->
        if field "binding" policy <> None then
          schema_invalid errors "agent.governance.policy.binding"
    | _ -> schema_invalid errors "agent.governance.policy.mode"

let check_tool_scope errors scope =
  if not (only_keys scope ["mode"; "names"]) then
    schema_invalid errors "agent.governance.toolScope"
  else
    match text_at "mode" scope with
    | "named" ->
        begin match field "names" scope with
        | Some (Array names) when names <> [] ->
            let seen = Hashtbl.create 8 in
            List.iter
              (fun name ->
                match name with
                | String text when text <> "" && not (Hashtbl.mem seen text) ->
                    Hashtbl.add seen text ()
                | _ -> schema_invalid errors "agent.governance.toolScope.names")
              names
        | _ -> schema_invalid errors "agent.governance.toolScope.names"
        end
    | "none" | "all-registered" ->
        if field "names" scope <> None then
          schema_invalid errors "agent.governance.toolScope.names"
    | _ -> schema_invalid errors "agent.governance.toolScope.mode"

let check_tools errors tools =
  match tools with
  | Array items ->
      List.iter
        (fun tool ->
          if not (only_keys tool ["name"; "binding"]) ||
             text_at "name" tool = "" || text_at "binding" tool = "" then
            schema_invalid errors "agent.tools")
        items
  | _ -> schema_invalid errors "agent.tools"

let check_limits errors limits =
  if not (only_keys limits ["maxSteps"]) then
    schema_invalid errors "agent.limits"
  else
    match field "maxSteps" limits with
    | None -> ()
    | Some _ ->
        begin match int_at "maxSteps" limits with
        | Some steps when steps >= 1 && steps <= 2_147_483_647 -> ()
        | _ -> schema_invalid errors "agent.limits.maxSteps"
        end

let check_extensions errors extensions =
  match extensions with
  | Array items ->
      List.iter
        (fun extension ->
          if not (only_keys extension ["id"; "required"; "config"]) ||
             not (extension_id (text_at "id" extension)) then
            schema_invalid errors "extensions"
          else begin
            (match field "required" extension with
             | Some value when not (is_bool value) ->
                 schema_invalid errors "extensions[].required"
             | _ -> ());
            (match field "config" extension with
             | Some value when not (is_object value) ->
                 schema_invalid errors "extensions[].config"
             | _ -> ())
          end)
        items
  | _ -> schema_invalid errors "extensions"

let check_mcp_servers errors servers =
  match servers with
  | Array items ->
      List.iter
        (fun server ->
          if not (only_keys server
                    ["id"; "transport"; "required"; "capabilities"; "binding"]) then
            schema_invalid errors "mcpServers"
          else begin
            if not (extension_id (text_at "id" server)) then
              schema_invalid errors "mcpServers";
            (match field "transport" server with
             | Some (String "host-bound") -> ()
             | _ -> schema_invalid errors "mcpServers.transport");
            (match field "required" server with
             | Some value when not (is_bool value) ->
                 schema_invalid errors "mcpServers.required"
             | _ -> ());
            if text_at "binding" server = "" then
              schema_invalid errors "mcpServers.binding";
            (match field "capabilities" server with
             | Some (Array capabilities) ->
                 let seen = Hashtbl.create 4 in
                 List.iter
                   (fun capability ->
                     match capability with
                     | String text
                       when List.mem text
                              ["tools.list"; "tools.call"; "tools.read"] ->
                         if Hashtbl.mem seen text then
                           schema_invalid errors "mcpServers.capabilities"
                         else Hashtbl.add seen text ()
                     | _ -> schema_invalid errors "mcpServers.capabilities")
                   capabilities
             | Some _ -> schema_invalid errors "mcpServers.capabilities"
             | None -> ())
          end)
        items
  | _ -> schema_invalid errors "mcpServers"

let schema_document root errors =
  if not (only_keys root
            ["apiVersion"; "contractVersion"; "agent"; "extensions"; "mcpServers"]) then
    schema_invalid errors "config"
  else begin
    if text_at "apiVersion" root <> "praxo.config/v1" then
      schema_invalid errors "apiVersion";
    if not (is_semver (text_at "contractVersion" root)) then
      schema_invalid errors "contractVersion";
    match field "agent" root with
    | Some agent when is_object agent ->
        if not (only_keys agent ["model"; "governance"; "tools"; "limits"; "requirements"]) then
          schema_invalid errors "agent"
        else begin
          (match field "model" agent with
           | Some model when is_object model -> check_model errors model
           | _ -> schema_invalid errors "agent.model");
          (match field "governance" agent with
           | Some governance when is_object governance ->
               if not (only_keys governance ["policy"; "toolScope"]) then
                 schema_invalid errors "agent.governance"
               else begin
                 (match field "policy" governance with
                  | Some policy when is_object policy -> check_policy errors policy
                  | Some _ -> schema_invalid errors "agent.governance.policy"
                  | None -> ());
                 (match field "toolScope" governance with
                  | Some scope when is_object scope -> check_tool_scope errors scope
                  | _ -> schema_invalid errors "agent.governance.toolScope")
               end
           | _ -> schema_invalid errors "agent.governance");
          (match field "tools" agent with Some tools -> check_tools errors tools | None -> ());
          (match field "limits" agent with
           | Some limits when is_object limits -> check_limits errors limits
           | Some _ -> schema_invalid errors "agent.limits"
           | None -> ());
          (match field "requirements" agent with
           | Some (Array requirements) ->
               let seen = Hashtbl.create 8 in
               List.iter
                 (fun requirement ->
                   match requirement with
                   | String text when valid_requirement text && not (Hashtbl.mem seen text) ->
                       Hashtbl.add seen text ()
                   | _ -> schema_invalid errors "agent.requirements")
                 requirements
           | Some _ -> schema_invalid errors "agent.requirements"
           | None -> ())
        end
    | _ -> schema_invalid errors "agent"
  end;
  (match field "extensions" root with
   | Some extensions -> check_extensions errors extensions
   | None -> ());
  (match field "mcpServers" root with
   | Some servers -> check_mcp_servers errors servers
   | None -> ())

let semantics_document root host_allow_no_policy errors =
  begin
  match field "agent" root with
  | Some agent when is_object agent ->
      begin match field "governance" agent with
      | Some governance when is_object governance ->
          (match field "policy" governance with
           | None -> errors := diag "semantics" "CONFIG_POLICY_REQUIRED"
                                "agent.governance.policy" :: !errors
           | Some policy when text_at "mode" policy = "none" && not host_allow_no_policy ->
               errors := diag "semantics" "CONFIG_POLICY_NOT_PERMITTED"
                          "agent.governance.policy" :: !errors
           | Some _ -> ());
          let tools = field "tools" agent in
          let names = ref [] in
          (match tools with
           | Some (Array items) ->
               List.iter
                 (fun tool ->
                   let name = text_at "name" tool in
                   if List.mem name !names then
                     errors := diag "semantics" "CONFIG_DUPLICATE_TOOL" "agent.tools" :: !errors;
                   names := name :: !names)
                 items
           | _ -> ());
          (match field "toolScope" governance with
           | Some scope when text_at "mode" scope = "named" ->
               (match field "names" scope with
                | Some (Array scope_names) ->
                    List.iter
                      (fun name ->
                        match name with
                        | String text when not (List.mem text !names) ->
                            errors := diag "semantics" "CONFIG_SCOPE_UNKNOWN_TOOL"
                                       "agent.governance.toolScope.names" :: !errors
                        | _ -> ())
                      scope_names
                | _ -> ())
           | _ -> ());
          let bindings = ref [] in
          (match field "policy" governance with
           | Some policy -> bindings := text_at "binding" policy :: !bindings
           | None -> ());
          (match tools with
           | Some (Array items) ->
               List.iter (fun tool -> bindings := text_at "binding" tool :: !bindings) items
           | _ -> ());
          List.iter
            (fun binding ->
              if binding <> "" && not (is_binding_text binding) then
                errors := diag "semantics" "CONFIG_BINDING_INVALID" "binding" :: !errors)
            !bindings
      | _ -> ()
      end
  | _ -> ()
  end;
  match field "extensions" root with
  | Some (Array extensions) ->
      let seen = Hashtbl.create 8 in
      List.iter
        (fun extension ->
          let identifier = text_at "id" extension in
          if Hashtbl.mem seen identifier then
            errors := diag "semantics" "CONFIG_DUPLICATE_EXTENSION" "extensions" :: !errors
          else Hashtbl.add seen identifier ())
        extensions
  | _ -> ();
  (match field "mcpServers" root with
   | Some (Array servers) ->
       let seen = Hashtbl.create 8 in
       let duplicate = ref false in
       List.iter
         (fun server ->
           let identifier = text_at "id" server in
           if Hashtbl.mem seen identifier then duplicate := true
           else Hashtbl.add seen identifier ();
           let binding = text_at "binding" server in
           if binding <> "" && not (is_binding_text binding) then
             errors := diag "semantics" "CONFIG_BINDING_INVALID" "mcpServers" :: !errors)
         servers;
       if !duplicate then
         errors := diag "semantics" "CONFIG_DUPLICATE_MCP_SERVER" "mcpServers" :: !errors
   | _ -> ())

let validate_document root host_allow_no_policy =
  let errors = ref [] in
  schema_document root errors;
  if !errors = [] then semantics_document root host_allow_no_policy errors;
  List.rev !errors

let validate_text text host_allow_no_policy =
  let parsed = parse_text text in
  match parsed.diagnostics with
  | [] -> validate_document parsed.root host_allow_no_policy
  | diagnostics -> diagnostics
