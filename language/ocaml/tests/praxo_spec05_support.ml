open Praxo_types
module P = Praxo_json

let check condition message =
  if not condition then failwith ("SPEC05 check failed: " ^ message)

let read_file path =
  let channel = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let is_spec_root path =
  Sys.file_exists (Filename.concat path "contract-0.5.0/correlation.json")

let rec find_spec_root directory depth =
  if depth > 12 then None
  else if is_spec_root directory then Some directory
  else
    let parent = Filename.dirname directory in
    if parent = directory then None else find_spec_root parent (depth + 1)

let rec search_up directory depth =
  if depth > 12 then None
  else match find_spec_root directory 0 with
    | Some root -> Some root
    | None ->
        let parent = Filename.dirname directory in
        if parent = directory then None else search_up parent (depth + 1)

let spec_root () =
  let configured = match Sys.getenv_opt "PRAXO_SPEC_ROOT" with
    | Some value when value <> "" ->
        (match find_spec_root value 0 with
         | Some root -> [root]
         | None -> [value; Filename.concat value "spec"])
    | _ -> [] in
  let rec try_candidates = function
    | [] ->
        (match search_up (Sys.getcwd ()) 0 with
         | Some root -> root
         | None -> failwith "SPEC 0.5.0 fixtures not found")
    | candidate :: rest ->
        match find_spec_root candidate 0 with
        | Some root -> root
        | None -> try_candidates rest in
  try_candidates configured

let fixture name =
  let root = spec_root () in
  P.parse_json (read_file (Filename.concat (Filename.concat root "contract-0.5.0") name))

let str_field key value = match P.field key value with Some (String text) -> text | _ -> ""
let bool_field key value = match P.field key value with Some (Bool flag) -> flag | _ -> false

let json_or_null input key =
  match P.field key input with Some item -> item | None -> Null

let maybe_null input key =
  match P.field key input with None -> None | Some Null -> None | Some value -> Some value

let arg_default input key default =
  match P.field key input with Some item -> item | None -> default

let arrays_of key value = match P.field key value with
  | Some (Array items) -> items
  | _ -> []

let sorted_keys fields = List.sort compare (List.map fst fields)

