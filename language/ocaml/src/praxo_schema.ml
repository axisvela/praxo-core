open Praxo_types
open Praxo_json

let pattern_matches = Praxo_portable_pattern.matches

let add_path paths path = paths @ [path]

let enum_errors fields data path =
  match find_last_field "enum" fields with
  | Some (Array choices) when choices <> [] ->
      if List.exists (fun choice -> json_equal choice data) choices then [] else [path]
  | _ -> []

let rec check_schema_shape schema depth =
  if depth > max_depth then raise (Schema_error "schema nesting exceeds capacity");
  match schema with
  | Object fields ->
      begin match find_last_field "type" fields with
      | None -> ()
      | Some (String _) -> ()
      | _ -> raise (Schema_error "invalid schema type")
      end;
      begin match find_last_field "properties" fields with
      | None -> ()
      | Some (Object properties) -> List.iter (fun (_, value) -> check_schema_shape value (depth + 1)) properties
      | _ -> raise (Schema_error "invalid properties")
      end;
      begin match find_last_field "items" fields with
      | None | Some Null -> ()
      | Some value -> check_schema_shape value (depth + 1)
      end;
      begin match find_last_field "required" fields with
      | None -> ()
      | Some (Array values) ->
          if not (List.for_all (function String _ -> true | _ -> false) values) then
            raise (Schema_error "invalid required")
      | _ -> raise (Schema_error "invalid required")
      end;
      begin match find_last_field "enum" fields with
      | None | Some (Array _) -> ()
      | _ -> raise (Schema_error "invalid enum")
      end;
      List.iter (fun name ->
        match find_last_field name fields with
        | None -> ()
        | Some (Number value) when Float.is_integer value && value >= 0.0 -> ()
        | _ -> raise (Schema_error "invalid length")) ["minLength"; "maxLength"];
      List.iter (fun name ->
        match find_last_field name fields with
        | None | Some (Number _) -> ()
        | _ -> raise (Schema_error "invalid bound")) ["minimum"; "maximum"];
      begin match find_last_field "pattern" fields with
      | None -> ()
      | Some (String pattern) -> Praxo_portable_pattern.validate_pattern pattern
      | _ -> raise (Schema_error "invalid pattern")
      end;
      begin match find_last_field "description" fields with
      | None | Some (String _) -> ()
      | _ -> raise (Schema_error "invalid description")
      end
  | _ -> raise (Schema_error "schema must be an object")

let rec validate_node schema data path depth =
  if depth > max_depth then raise (Schema_error "schema nesting exceeds capacity");
  match schema with
  | Object fields ->
      begin match data with
      | Null ->
          begin match find_last_field "type" fields with
          | Some (String kind) when kind <> "" -> [path]
          | _ -> enum_errors fields data path
          end
      | _ ->
          let kind = match find_last_field "type" fields with Some (String kind) -> kind | _ -> "" in
          if kind = "" then enum_errors fields data path
          else if kind = "object" then
            begin match data with
            | Object values ->
                let required_errors =
                  match find_last_field "required" fields with
                  | Some (Array names) ->
                      List.filter_map (function
                        | String name -> if find_last_field name values = None then Some (path ^ "." ^ name) else None
                        | _ -> None) names
                  | _ -> []
                in
                let property_errors =
                  match find_last_field "properties" fields with
                  | Some (Object properties) ->
                      List.concat_map (fun (name, property_schema) ->
                        match find_last_field name values with
                        | Some value -> validate_node property_schema value (path ^ "." ^ name) (depth + 1)
                        | None -> []) properties
                  | _ -> []
                in
                required_errors @ property_errors @ enum_errors fields data path
            | _ -> [path]
            end
          else if kind = "array" then
            begin match data with
            | Array values ->
                let item_errors =
                  match find_last_field "items" fields with
                  | Some item_schema ->
                      List.concat (List.mapi (fun index value -> validate_node item_schema value (Printf.sprintf "%s[%d]" path index) (depth + 1)) values)
                  | _ -> []
                in
                item_errors @ enum_errors fields data path
            | _ -> [path]
            end
          else if kind = "string" then
            begin match data with
            | String value ->
                let length = match codepoint_count value with Some count -> count | None -> raise (Schema_error "invalid UTF-8 data") in
                let bounds =
                  let check name condition =
                    match find_last_field name fields with
                    | Some (Number limit) when limit > 0.0 && condition (float_of_int length) limit -> [path]
                    | _ -> []
                  in
                  check "minLength" (fun actual limit -> actual < limit) @
                  check "maxLength" (fun actual limit -> actual > limit)
                in
                let pattern =
                  match find_last_field "pattern" fields with
                  | Some (String pattern) -> if pattern_matches pattern value then [] else [path]
                  | _ -> []
                in
                bounds @ pattern @ enum_errors fields data path
            | _ -> [path]
            end
          else if kind = "number" || kind = "integer" then
            begin match data with
            | Number number when kind = "integer" && not (Float.is_integer number) -> [path]
            | Number number ->
                let enum = enum_errors fields data path in
                let minimum =
                  match find_last_field "minimum" fields with
                  | Some (Number limit) when limit <> 0.0 && number < limit -> [path]
                  | _ -> []
                in
                let maximum =
                  match find_last_field "maximum" fields with
                  | Some (Number limit) when limit <> 0.0 && number > limit -> [path]
                  | _ -> []
                in
                enum @ minimum @ maximum
            | _ -> [path]
            end
          else if kind = "boolean" then
            begin match data with
            | Bool _ -> enum_errors fields data path
            | _ -> [path]
            end
          else [path]
      end
  | _ -> raise (Schema_error "schema must be an object")

let validate_schema schema data =
  check_schema_shape schema 0;
  validate_node schema data "$" 0

