type diagnostic = {
  stage : string;
  code : string;
  path : string list;
  message : string;
}

let make ?(path = []) stage code message = { stage; code; path; message }

let pair diagnostic = diagnostic.stage ^ "/" ^ diagnostic.code

let stage_rank = function
  | "parse" -> 0
  | "schema" -> 1
  | "semantics" -> 2
  | "binding" -> 3
  | "run" -> 4
  | _ -> 9

let rec compare_path left right =
  match left, right with
  | [], [] -> 0
  | [], _ -> -1
  | _, [] -> 1
  | l :: ls, r :: rs ->
      let by_head = compare l r in
      if by_head <> 0 then by_head else compare_path ls rs

let compare left right =
  let by_stage = compare (stage_rank left.stage) (stage_rank right.stage) in
  if by_stage <> 0 then by_stage
  else
    let by_path = compare_path left.path right.path in
    if by_path <> 0 then by_path else compare left.code right.code

let sort diagnostics = List.sort compare diagnostics
