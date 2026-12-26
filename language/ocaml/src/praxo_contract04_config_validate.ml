open Praxo_core
module J = Praxo_contract04_json
module S = Praxo_contract04_config_schema

let supported_contract = "0.4.0"
let legacy_contract = "0.3.0"

let diag path code message =
  Praxo_contract04_diag.make ~path "semantics" code message

let add out diagnostic = out := diagnostic :: !out

let is_semver_text = S.is_semver_text

let mapping_or_empty value = if J.is_object value then value else Object []

let binding_safe value =
  value <> "" && value.[0] <> '.' &&
  not (J.contains_substring value "://") &&
  not (J.contains_substring value "/") &&
  not (J.contains_substring value "\\") &&
  not (J.contains_substring value " ") &&
  not (J.contains_substring value "\t") &&
  not (J.contains_substring value "\n")

let semantic_diagnostics ?(host_allow_no_policy = false) document =
  let out = ref [] in
  (match J.string_field "contractVersion" document with
   | Some text when is_semver_text text && text <> supported_contract ->
       add out (diag ["contractVersion"] "CONFIG_CONTRACT_UNSUPPORTED"
         "execution contract must match the installed release")
   | _ -> ());
  let agent = mapping_or_empty (match J.field "agent" document with Some v -> v | None -> Null) in
  let governance =
    mapping_or_empty (match J.field "governance" agent with Some v -> v | None -> Null) in
  (match J.field "policy" governance with
   | None | Some Null ->
       add out (diag ["agent"; "governance"; "policy"] "CONFIG_POLICY_REQUIRED"
         "policy must be explicitly configured or explicitly opted out")
   | Some _ -> ());
  let policy = mapping_or_empty (match J.field "policy" governance with Some v -> v | None -> Null) in
  if J.string_field "mode" policy = Some "none" && not host_allow_no_policy then
    add out (diag ["agent"; "governance"; "policy"; "mode"] "CONFIG_POLICY_NOT_PERMITTED"
      "no-policy mode requires a trusted host opt-in");
  (match J.field "binding" policy with
   | Some (String binding) when not (binding_safe binding) ->
       add out (diag ["agent"; "governance"; "policy"; "binding"] "CONFIG_BINDING_INVALID"
         "binding must be a stable identifier, not a URL or path")
   | _ -> ());
  let declared_tools = ref [] in
  let duplicate_tools = ref [] in
  (match J.field "tools" agent with
   | Some (Array items) ->
       List.iteri (fun index item ->
         let entry = mapping_or_empty item in
         (match J.field "name" entry with
          | Some (String name) ->
              if List.mem name !declared_tools then begin
                if not (List.mem name !duplicate_tools) then
                  duplicate_tools := !duplicate_tools @ [name]
              end else declared_tools := !declared_tools @ [name]
          | _ -> ());
         match J.field "binding" entry with
         | Some (String binding) when not (binding_safe binding) ->
             add out (diag ["agent"; "tools"; string_of_int index; "binding"]
               "CONFIG_BINDING_INVALID"
               "binding must be a stable identifier, not a URL or path")
         | _ -> ()
       ) items
   | _ -> ());
  List.iter (fun _ ->
    add out (diag ["agent"; "tools"] "CONFIG_DUPLICATE_TOOL" "duplicate tool name")
  ) !duplicate_tools;
  let scope_node =
    mapping_or_empty (match J.field "toolScope" governance with Some v -> v | None -> Null) in
  if J.string_field "mode" scope_node = Some "named" then begin
    match J.field "names" scope_node with
    | Some (Array names) ->
        List.iteri (fun index name_value ->
          match name_value with
          | String name when not (List.mem name !declared_tools) ->
              add out (diag ["agent"; "governance"; "toolScope"; "names"; string_of_int index]
                "CONFIG_SCOPE_UNKNOWN_TOOL" "named scope references undeclared tool")
          | _ -> ()
        ) names
    | _ -> ()
  end;
  let declared_extensions = Hashtbl.create 4 in
  let duplicate_extension = ref false in
  (match J.field "extensions" document with
   | Some (Array items) ->
       List.iter (fun item ->
         match J.string_field "id" (mapping_or_empty item) with
         | Some identifier ->
             if Hashtbl.mem declared_extensions identifier then duplicate_extension := true
             else Hashtbl.add declared_extensions identifier ()
         | None -> ()) items
   | _ -> ());
  if !duplicate_extension then
    add out (diag ["extensions"] "CONFIG_DUPLICATE_EXTENSION" "duplicate extension id");
  let declared_servers = Hashtbl.create 4 in
  let duplicate_server = ref false in
  (match J.field "mcpServers" document with
   | Some (Array items) ->
       List.iteri (fun index item ->
         let server = mapping_or_empty item in
         (match J.string_field "id" server with
          | Some identifier ->
              if Hashtbl.mem declared_servers identifier then duplicate_server := true
              else Hashtbl.add declared_servers identifier ()
          | None -> ());
         match J.string_field "binding" server with
         | Some binding when binding <> "" && not (binding_safe binding) ->
             add out (diag ["mcpServers"; string_of_int index; "binding"]
               "CONFIG_BINDING_INVALID"
               "binding must be a stable identifier, not a URL or path")
         | _ -> ()
       ) items
   | _ -> ());
  if !duplicate_server then
    add out (diag ["mcpServers"] "CONFIG_DUPLICATE_MCP_SERVER" "duplicate MCP server id");
  List.rev !out

let validate_document ?(host_allow_no_policy = false) document =
  let combined =
    S.schema_diagnostics document @ semantic_diagnostics ~host_allow_no_policy document
  in
  Praxo_contract04_diag.sort combined

type parse_result = {
  has_document : bool;
  document : json;
  diagnostics : Praxo_contract04_diag.diagnostic list;
}

let parse_contract04_bytes ?(host_allow_no_policy = false) bytes =
  match J.parse_object_traced bytes with
  | Error code ->
      { has_document = false; document = Null;
        diagnostics = [Praxo_contract04_diag.make "parse" code "invalid configuration JSON"] }
  | Ok (document, _) ->
      { has_document = true; document;
        diagnostics = validate_document ~host_allow_no_policy document }

let parse_contract04 ?(host_allow_no_policy = false) text =
  parse_contract04_bytes ~host_allow_no_policy text

let validate_contract04_bytes ?(host_allow_no_policy = false) bytes =
  (parse_contract04_bytes ~host_allow_no_policy bytes).diagnostics

let validate_contract04 ?(host_allow_no_policy = false) text =
  validate_contract04_bytes ~host_allow_no_policy text
