open Praxo_core

type portable_status =
  | Portable_ok
  | Invalid_json
  | Invalid_schema
  | Invalid_semantics

type portable_report = { code : string; path : string }

type portable_config = {
  root : json;
  local_id : string;
  app_name : string;
  app_description : string;
  model_id : string;
  log_level : string;
  profile_mode : string;
  profile_effort : string;
}

let empty_config =
  { root = Null; local_id = ""; app_name = ""; app_description = "";
    model_id = ""; log_level = ""; profile_mode = ""; profile_effort = "" }

let is_space = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false
let is_digit c = c >= '0' && c <= '9'

let is_alnum c =
  is_digit c || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')

let rec field key = function
  | Object fields ->
      let rec find = function
        | [] -> None
        | (name, value) :: rest -> if name = key then Some value else find rest
      in
      find fields
  | _ -> None

let text_at key value =
  match field key value with Some (String text) -> text | _ -> ""

let is_object = function Object _ -> true | _ -> false
let is_array = function Array _ -> true | _ -> false
let is_null = function Null -> true | _ -> false
let is_string = function String _ -> true | _ -> false
let is_bool = function Bool _ -> true | _ -> false

let only_keys value allowed =
  match value with
  | Object fields ->
      List.for_all (fun (key, _) -> List.mem key allowed) fields
  | _ -> false

let token_text text =
  let length = String.length text in
  length > 0 && not (is_space text.[0]) && not (is_space text.[length - 1])

let ident_segment segment =
  let length = String.length segment in
  length > 0 &&
  (let rec loop index =
     if index >= length then true
     else (is_alnum segment.[index] || segment.[index] = '_') && loop (index + 1)
   in
   loop 0)

let id_text text =
  let length = String.length text in
  if length < 3 then false
  else begin
    let version = ref (-1) in
    for index = 0 to length - 3 do
      if text.[index] = '.' && text.[index + 1] = 'v' && is_digit text.[index + 2] then
        version := index
    done;
    if !version <= 0 then false
    else
      match (try Some (String.index text '.') with Not_found -> None) with
      | None -> false
      | Some dot ->
          if dot >= !version then false
          else begin
            let rec digits index =
              if index >= length then true
              else is_digit text.[index] && digits (index + 1)
            in
            if not (digits (!version + 2)) then false
            else begin
              let rec segments start index =
                if index > !version then true
                else if index = !version || text.[index] = '.' then
                  ident_segment (String.sub text start (index - start))
                  && segments (index + 1) (index + 1)
                else segments start (index + 1)
              in
              segments 0 0
            end
          end
  end

let model_text text =
  let length = String.length text in
  if length = 0 || not (is_alnum text.[0]) then false
  else
    let rec loop index =
      if index >= length then true
      else
        let ch = text.[index] in
        (is_alnum ch || ch = '.' || ch = '_' || ch = ':' || ch = '/' || ch = '-')
        && loop (index + 1)
    in
    loop 1

let tool_text text =
  let length = String.length text in
  if length = 0 then false
  else
    let rec loop index =
      if index >= length then true
      else
        let ch = text.[index] in
        (is_alnum ch || ch = '_' || ch = '.' || ch = ':' || ch = '-')
        && loop (index + 1)
    in
    loop 0

let enum_value value allowed =
  match value with String text -> List.mem text allowed | _ -> false

let schema_fail report path =
  report := { code = "INVALID_SCHEMA"; path };
  false

let semantics_fail report path =
  report := { code = "INVALID_SEMANTICS"; path };
  false

let schema_app report root =
  match field "app" root with
  | Some app ->
      if not (only_keys app ["name"; "description"]) then schema_fail report "app"
      else if not (token_text (text_at "name" app)) then schema_fail report "app.name"
      else
        (match field "description" app with
         | Some description when not (is_string description) ->
             schema_fail report "app.description"
         | _ -> true)
  | None -> schema_fail report "app"

let schema_model report root =
  match field "model" root with
  | Some model ->
      if not (only_keys model ["id"; "params"]) then schema_fail report "model"
      else if not (model_text (text_at "id" model)) then schema_fail report "model.id"
      else
        (match field "params" model with
         | None -> true
         | Some params ->
             let valid =
               match params with
               | Object entries ->
                   List.for_all
                     (fun (_, value) ->
                       match value with Object _ | Array _ | Null -> false | _ -> true)
                     entries
               | _ -> false
             in
             if valid then true else schema_fail report "model.params")
  | None -> schema_fail report "model"

let schema_tool report tool =
  if not (only_keys tool ["name"; "description"; "inputSchema"; "approval"]) then
    schema_fail report "tools"
  else if not (tool_text (text_at "name" tool)) then schema_fail report "tools[].name"
  else
    match field "description" tool with
    | Some description when not (is_string description) ->
        schema_fail report "tools[].description"
    | _ ->
        match field "inputSchema" tool with
        | Some schema when not (is_object schema || is_array schema || is_bool schema) ->
            schema_fail report "tools[].inputSchema"
        | _ ->
            match field "approval" tool with
            | Some approval when not (is_object approval) ->
                schema_fail report "tools[].approval"
            | _ -> true

let schema_tools report root =
  match field "tools" root with
  | None -> true
  | Some (Array tools) -> List.for_all (schema_tool report) tools
  | Some _ -> schema_fail report "tools"

let schema_mcp report root =
  match field "mcp_servers" root with
  | None -> true
  | Some (Object servers) ->
      List.for_all
        (fun (_, server) ->
          if not (only_keys server ["ref"; "transport"]) then
            schema_fail report "mcp_servers"
          else if not (token_text (text_at "ref" server)) then
            schema_fail report "mcp_servers[].ref"
          else
            match field "transport" server with
            | Some transport when not (enum_value transport ["stdio"; "http"; "sse"]) ->
                schema_fail report "mcp_servers[].transport"
            | _ -> true)
        servers
  | Some _ -> schema_fail report "mcp_servers"

let schema_policy report root =
  match field "policy" root with
  | None -> true
  | Some policy ->
      if not (only_keys policy ["file"]) then schema_fail report "policy"
      else
        match field "file" policy with
        | Some file when not (is_string file) -> schema_fail report "policy.file"
        | _ -> true

let schema_observability report root =
  match field "observability" root with
  | None -> true
  | Some observability ->
      if not (only_keys observability ["log_level"]) then
        schema_fail report "observability"
      else
        match field "log_level" observability with
        | Some level when not (enum_value level ["debug"; "info"; "warn"; "error"]) ->
            schema_fail report "observability.log_level"
        | _ -> true

let schema_profile report root =
  match field "profile" root with
  | None -> true
  | Some profile ->
      if not (only_keys profile ["mode"; "effort"]) then schema_fail report "profile"
      else
        let mode_ok =
          match field "mode" profile with
          | Some mode -> enum_value mode ["neutral"; "react"; "reflexion"]
          | None -> true
        in
        if not mode_ok then schema_fail report "profile.mode"
        else
          let effort_ok =
            match field "effort" profile with
            | Some effort -> enum_value effort ["low"; "medium"; "high"]
            | None -> true
          in
          if not effort_ok then schema_fail report "profile.effort" else true

let schema_extensions report root =
  match field "extensions" root with
  | None -> true
  | Some (Array extensions) ->
      List.for_all
        (fun extension ->
          if not (only_keys extension ["id"; "required"; "config"]) then
            schema_fail report "extensions"
          else if not (id_text (text_at "id" extension)) then
            schema_fail report "extensions[].id"
          else
            match field "required" extension with
            | Some required when not (is_bool required) ->
                schema_fail report "extensions[].required"
            | _ -> true)
        extensions
  | Some _ -> schema_fail report "extensions"

let schema_root report root =
  let allowed =
    ["localId"; "core_config_version"; "app"; "model"; "tools"; "policy";
     "mcp_servers"; "observability"; "extensions"; "profile"]
  in
  if not (only_keys root allowed) then schema_fail report "config"
  else if not (token_text (text_at "localId" root)) then schema_fail report "localId"
  else if text_at "core_config_version" root <> "1.0" then
    schema_fail report "core_config_version"
  else
    schema_app report root && schema_model report root && schema_tools report root
    && schema_mcp report root && schema_policy report root
    && schema_observability report root && schema_profile report root
    && schema_extensions report root

let duplicate_keys root =
  let rec scan seen = function
    | [] -> false
    | (key, value) :: rest ->
        List.mem key seen || scan (key :: seen) rest
  in
  let rec check = function
    | Object fields ->
        scan [] fields || List.exists (fun (_, value) -> check value) fields
    | Array items -> List.exists check items
    | _ -> false
  in
  check root

let semantics_tools report root =
  match field "tools" root with
  | Some (Array tools) ->
      let rec loop seen = function
        | [] -> true
        | tool :: rest ->
            let name = text_at "name" tool in
            if List.mem name seen then schema_fail report "tools[].name"
            else loop (name :: seen) rest
      in
      loop [] tools
  | _ -> true

let semantics_identity report root =
  match field "app" root with
  | Some app when text_at "name" app = text_at "localId" root ->
      semantics_fail report "app.name"
  | _ -> true

let semantics_extensions report known root =
  match field "extensions" root with
  | Some (Array extensions) ->
      let rec loop seen = function
        | [] -> true
        | extension :: rest ->
            let identifier = text_at "id" extension in
            if List.mem identifier seen then
              semantics_fail report "extensions[].id"
            else
              let required =
                match field "required" extension with
                | Some (Bool false) -> false
                | _ -> true
              in
              if required && not (known identifier) then
                semantics_fail report "extensions[].id"
              else loop (identifier :: seen) rest
      in
      loop [] extensions
  | _ -> true

let parse_root text =
  try Some (parse_json text) with Json_error _ -> None

let validate ?(known = fun _ -> false) text =
  match parse_root text with
  | None -> (Invalid_json, { code = "INVALID_JSON"; path = "config" })
  | Some root ->
      if duplicate_keys root then
        (Invalid_json, { code = "INVALID_JSON"; path = "config" })
      else begin
        let report = ref { code = ""; path = "" } in
        if not (schema_root report root) then (Invalid_schema, !report)
        else if not (semantics_tools report root) then (Invalid_schema, !report)
        else if not (semantics_identity report root) then (Invalid_semantics, !report)
        else if not (semantics_extensions report known root) then
          (Invalid_semantics, !report)
        else (Portable_ok, !report)
      end

let load ?(known = fun _ -> false) text =
  match validate ~known text with
  | Portable_ok, report ->
      begin match parse_root text with
      | None -> (Invalid_json, empty_config, report)
      | Some root ->
          let config =
            { root;
              local_id = text_at "localId" root;
              app_name = text_at "name" (match field "app" root with Some app -> app | None -> Null);
              app_description =
                text_at "description" (match field "app" root with Some app -> app | None -> Null);
              model_id = text_at "id" (match field "model" root with Some model -> model | None -> Null);
              log_level =
                text_at "log_level"
                  (match field "observability" root with Some value -> value | None -> Null);
              profile_mode =
                text_at "mode" (match field "profile" root with Some value -> value | None -> Null);
              profile_effort =
                text_at "effort" (match field "profile" root with Some value -> value | None -> Null) }
          in
          (Portable_ok, config, report)
      end
  | status, report -> (status, empty_config, report)

let allows_tool config name =
  match field "tools" config.root with
  | Some (Array tools) ->
      List.exists (fun tool -> text_at "name" tool = name) tools
  | _ -> false
