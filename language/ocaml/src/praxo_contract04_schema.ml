open Praxo_core
module J = Praxo_contract04_json

let is_finite n = classify_float n <> FP_nan && classify_float n <> FP_infinite

let matches_type kind data =
  match kind with
  | "object" -> J.is_object data
  | "array" -> J.is_array data
  | "string" -> J.is_string data
  | "boolean" -> J.is_bool data
  | "null" -> J.is_null data
  | "number" -> (match data with Number n -> is_finite n | _ -> false)
  | "integer" ->
      (match data with Number n -> is_finite n && Float.is_integer n | _ -> false)
  | _ -> false

let unescape_pointer part =
  let buf = Buffer.create (String.length part) in
  let i = ref 0 in
  while !i < String.length part do
    if part.[!i] = '~' && !i + 1 < String.length part && part.[!i + 1] = '1' then begin
      Buffer.add_char buf '/'; i := !i + 2
    end else if part.[!i] = '~' && !i + 1 < String.length part && part.[!i + 1] = '0' then begin
      Buffer.add_char buf '~'; i := !i + 2
    end else begin
      Buffer.add_char buf part.[!i]; incr i
    end
  done;
  Buffer.contents buf

let resolve_ref ref_value root =
  match ref_value with
  | String text when String.length text >= 1 && text.[0] = '#' ->
      if text = "#" then Some root
      else
        let parts = String.split_on_char '/' (String.sub text 2 (String.length text - 2)) in
        List.fold_left (fun acc part ->
          match acc with
          | None -> None
          | Some node ->
              let p = unescape_pointer part in
              match node with
              | Object _ -> J.field p node
              | Array items ->
                  (match int_of_string_opt p with
                   | Some i when i >= 0 && i < List.length items -> Some (List.nth items i)
                   | _ -> None)
              | _ -> None) (Some root) parts
  | _ -> None

let utf8_length = J.utf8_length

let rec check_node schema data root depth =
  if depth > 128 then false
  else
    match schema with
    | Bool b -> b
    | Object _ ->
        let ref_ok =
          match J.field "$ref" schema with
          | Some ref_value ->
              (match resolve_ref ref_value root with
               | Some target -> check_node target data root (depth + 1)
               | None -> false)
          | None -> true
        in
        if not ref_ok then false
        else
          let type_ok =
            match J.field "type" schema with
            | None -> true
            | Some (String kind) -> matches_type kind data
            | Some (Array kinds) ->
                List.exists (function String kind -> matches_type kind data | _ -> false) kinds
            | Some _ -> false
          in
          if not type_ok then false
          else
            let const_ok =
              match J.field "const" schema with
              | None -> true
              | Some expected -> J.json_equal expected data
            in
            let enum_ok =
              match J.field "enum" schema with
              | Some (Array choices) -> List.exists (fun c -> J.json_equal c data) choices
              | Some _ -> false
              | None -> true
            in
            const_ok && enum_ok && check_combinators schema data root depth
            && check_by_kind schema data root depth
    | _ -> true

and check_combinators schema data root depth =
  let all_of_ok =
    match J.field "allOf" schema with
    | Some (Array subs) -> List.for_all (fun s -> check_node s data root (depth + 1)) subs
    | Some _ -> false
    | None -> true
  in
  let any_of_ok =
    match J.field "anyOf" schema with
    | Some (Array subs) -> List.exists (fun s -> check_node s data root (depth + 1)) subs
    | Some _ -> false
    | None -> true
  in
  let one_of_ok =
    match J.field "oneOf" schema with
    | Some (Array subs) ->
        List.fold_left (fun count s ->
          count + (if check_node s data root (depth + 1) then 1 else 0)) 0 subs = 1
    | Some _ -> false
    | None -> true
  in
  let not_ok =
    match J.field "not" schema with
    | None -> true
    | Some sub -> not (check_node sub data root (depth + 1))
  in
  let cond_ok =
    match J.field "if" schema with
    | None -> true
    | Some cond ->
        if check_node cond data root (depth + 1) then
          (match J.field "then" schema with
           | None -> true
           | Some branch -> check_node branch data root (depth + 1))
        else
          (match J.field "else" schema with
           | None -> true
           | Some branch -> check_node branch data root (depth + 1))
  in
  all_of_ok && any_of_ok && one_of_ok && not_ok && cond_ok

and check_by_kind schema data root depth =
  match data with
  | Object fields -> check_object schema data fields root depth
  | Array items -> check_array schema items root depth
  | String s -> check_string schema s
  | Number n when is_finite n -> check_number schema n
  | _ -> true

and check_object schema _data fields root depth =
  let required_ok =
    match J.field "required" schema with
    | None -> true
    | Some (Array names) ->
        List.for_all (function String name -> List.mem_assoc name fields | _ -> false) names
    | Some _ -> false
  in
  let properties =
    match J.field "properties" schema with Some (Object p) -> p | _ -> []
  in
  let properties_ok =
    List.for_all (fun (name, child_schema) ->
      match List.assoc_opt name fields with
      | Some value -> check_node child_schema value root (depth + 1)
      | None -> true) properties
  in
  let additional_ok =
    match J.field "additionalProperties" schema with
    | None | Some (Bool true) -> true
    | Some (Bool false) ->
        List.for_all (fun (key, _) -> List.mem_assoc key properties) fields
    | Some (Object _ as sub) ->
        List.for_all (fun (key, value) ->
          if List.mem_assoc key properties then true
          else check_node sub value root (depth + 1)) fields
    | Some _ -> false
  in
  let count = List.length fields in
  let min_p = match J.field "minProperties" schema with Some (Number n) -> count >= int_of_float n | _ -> true in
  let max_p = match J.field "maxProperties" schema with Some (Number n) -> count <= int_of_float n | _ -> true in
  required_ok && properties_ok && additional_ok && min_p && max_p

and check_array schema items root depth =
  let items_ok =
    match J.field "items" schema with
    | Some sub when not (J.is_array sub) ->
        List.for_all (fun item -> check_node sub item root (depth + 1)) items
    | Some (Array subs) ->
        List.for_all (fun (i, sub) ->
          i >= List.length items || check_node sub (List.nth items i) root (depth + 1))
          (List.mapi (fun i sub -> (i, sub)) subs)
    | Some Null -> true
    | Some _ -> false
    | None -> true
  in
  let count = List.length items in
  let min_i = match J.field "minItems" schema with Some (Number n) -> count >= int_of_float n | _ -> true in
  let max_i = match J.field "maxItems" schema with Some (Number n) -> count <= int_of_float n | _ -> true in
  let unique_ok =
    match J.field "uniqueItems" schema with
    | Some (Bool true) ->
        let rec pairwise = function
          | [] -> true
          | hd :: tl -> not (List.exists (fun x -> J.json_equal hd x) tl) && pairwise tl
        in
        pairwise items
    | _ -> true
  in
  items_ok && min_i && max_i && unique_ok

and check_string schema s =
  let len = utf8_length s in
  let min_l = match J.field "minLength" schema with Some (Number n) -> len >= int_of_float n | _ -> true in
  let max_l = match J.field "maxLength" schema with Some (Number n) -> len <= int_of_float n | _ -> true in
  let pattern_ok =
    match J.field "pattern" schema with
    | Some (String pat) ->
        (try Praxo_portable_pattern.matches pat s with _ -> false)
    | Some _ -> false
    | None -> true
  in
  let format_ok =
    match J.field "format" schema with
    | Some (String "uri") ->
        let len_s = String.length s in
        let valid_char i c =
          (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
          (i > 0 && ((c >= '0' && c <= '9') || c = '+' || c = '-' || c = '.'))
        in
        let rec scheme i =
          if i >= len_s then false
          else if s.[i] = ':' then i > 0
          else if valid_char i s.[i] then scheme (i + 1)
          else false
        in
        len_s > 0 &&
        (match s.[0] with 'a'..'z' | 'A'..'Z' -> scheme 1 | _ -> false)
    | _ -> true
  in
  min_l && max_l && pattern_ok && format_ok

and check_number schema n =
  let min_v = match J.field "minimum" schema with Some (Number b) -> n >= b | _ -> true in
  let max_v = match J.field "maximum" schema with Some (Number b) -> n <= b | _ -> true in
  let ex_min = match J.field "exclusiveMinimum" schema with Some (Number b) -> n > b | _ -> true in
  let ex_max = match J.field "exclusiveMaximum" schema with Some (Number b) -> n < b | _ -> true in
  min_v && max_v && ex_min && ex_max

let is_valid ~schema document = check_node schema document schema 0
