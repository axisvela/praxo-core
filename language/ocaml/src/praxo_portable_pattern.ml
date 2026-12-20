open Praxo_types
open Praxo_portable_types
type translation = {
  t_next : int;
  t_charset : charset;
  t_matcher : char_matcher;
  t_single : int option;
  t_boundary : bool;
}
let decode_utf8 text =
  let length = String.length text in
  let codepoints = ref [] in
  let index = ref 0 in
  while !index < length do
    let lead = Char.code text.[!index] in
    if lead < 0x80 then begin
      codepoints := lead :: !codepoints;
      incr index
    end else begin
      let extra, minimum, initial =
        if lead >= 0xc2 && lead <= 0xdf then (1, 0x80, lead land 0x1f)
        else if lead >= 0xe0 && lead <= 0xef then (2, 0x800, lead land 0x0f)
        else if lead >= 0xf0 && lead <= 0xf4 then (3, 0x10000, lead land 0x07)
        else (-1, 0, 0)
      in
      if extra < 0 || !index + extra >= length then
        fail "invalid UTF-8 pattern";
      let value = ref initial in
      let valid = ref true in
      for offset = 1 to extra do
        let byte = Char.code text.[!index + offset] in
        if byte land 0xc0 <> 0x80 then valid := false;
        value := (!value lsl 6) lor (byte land 0x3f)
      done;
      if not !valid || !value < minimum || !value > 0x10ffff ||
         (!value >= 0xd800 && !value <= 0xdfff) then
        fail "invalid UTF-8 pattern";
      codepoints := !value :: !codepoints;
      index := !index + extra + 1
    end
  done;
  Array.of_list (List.rev !codepoints)
let is_ascii_digit cp = cp >= 48 && cp <= 57
let is_escape_alnum cp =
  if cp < 128 then
    is_ascii_digit cp || (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122)
  else
    (cp >= 0x00c0 && cp <= 0x02ff) ||
    (cp >= 0x0370 && cp <= 0x1fff) ||
    (cp >= 0x2c00 && cp <= 0x2fff) ||
    (cp >= 0x3040 && cp <= 0x30ff) ||
    (cp >= 0x3400 && cp <= 0x9fff) ||
    (cp >= 0xac00 && cp <= 0xd7af) ||
    (cp >= 0xf900 && cp <= 0xfaff) ||
    (cp >= 0x20000 && cp <= 0x2fa1f)
let hex_value cp =
  if cp >= 48 && cp <= 57 then cp - 48
  else if cp >= 97 && cp <= 102 then cp - 87
  else if cp >= 65 && cp <= 70 then cp - 55
  else -1
type frame = {
  gs : group_state;
  mutable current : node list;
  mutable branches : node list;
}
type parser = {
  chars : int array;
  length : int;
  mutable index : int;
  mutable stack : frame list;
  mutable last : (node * atom_info) option;
}
let make_sequence reversed_nodes =
  match List.rev reversed_nodes with
  | [] -> make_node Empty
  | [ node ] -> node
  | nodes -> make_node (Concat nodes)
let flush_atom parser =
  match parser.last with
  | None -> ()
  | Some (node, info) ->
      let top = List.hd parser.stack in
      add_unquantified top.gs info;
      top.current <- node :: top.current;
      parser.last <- None
let single_escape cp next =
  { t_next = next; t_charset = single_charset cp;
    t_matcher = single_matcher cp; t_single = Some cp; t_boundary = false }
let translate_escape parser start in_class =
  let chars = parser.chars in
  let length = parser.length in
  if start + 1 >= length then fail "trailing backslash";
  let next = chars.(start + 1) in
  if next = 100 then
    { t_next = start + 2;
      t_charset = predicate_charset "0123456789" false;
      t_matcher = { negated = false; dot = false; ranges = [ (48, 57) ] };
      t_single = None; t_boundary = false }
  else if next = 68 then begin
    if in_class then fail "unsupported negated shorthand inside class";
    { t_next = start + 2;
      t_charset = predicate_charset "0123456789" true;
      t_matcher = { negated = true; dot = false; ranges = [ (48, 57) ] };
      t_single = None; t_boundary = false }
  end else if next = 119 then
    { t_next = start + 2;
      t_charset = predicate_charset
          "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_" false;
      t_matcher = { negated = false; dot = false;
                    ranges = [ (48, 57); (65, 90); (95, 95); (97, 122) ] };
      t_single = None; t_boundary = false }
  else if next = 87 then begin
    if in_class then fail "unsupported negated shorthand inside class";
    { t_next = start + 2;
      t_charset = predicate_charset
          "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_" true;
      t_matcher = { negated = true; dot = false;
                    ranges = [ (48, 57); (65, 90); (95, 95); (97, 122) ] };
      t_single = None; t_boundary = false }
  end else if next = 115 then
    { t_next = start + 2;
      t_charset = predicate_charset " \t\n\012\r" false;
      t_matcher = { negated = false; dot = false;
                    ranges = [ (32, 32); (9, 9); (10, 10); (12, 12); (13, 13) ] };
      t_single = None; t_boundary = false }
  else if next = 83 then begin
    if in_class then fail "unsupported negated shorthand inside class";
    { t_next = start + 2;
      t_charset = predicate_charset " \t\n\012\r" true;
      t_matcher = { negated = true; dot = false;
                    ranges = [ (32, 32); (9, 9); (10, 10); (12, 12); (13, 13) ] };
      t_single = None; t_boundary = false }
  end else if next = 98 || next = 66 then begin
    if in_class then fail "word boundary inside class unsupported";
    { t_next = start + 2; t_charset = empty_charset ();
      t_matcher = empty_matcher; t_single = None; t_boundary = true }
  end else if next = 110 then single_escape 10 (start + 2)
  else if next = 114 then single_escape 13 (start + 2)
  else if next = 116 then single_escape 9 (start + 2)
  else if next = 102 then single_escape 12 (start + 2)
  else if next = 120 then begin
    if start + 4 > length then fail "invalid hex escape";
    let high = hex_value chars.(start + 2) in
    let low = hex_value chars.(start + 3) in
    if high < 0 || low < 0 then fail "invalid hex escape";
    single_escape ((high lsl 4) lor low) (start + 4)
  end else begin
    if is_escape_alnum next || next = 95 then fail "unsupported regex escape";
    single_escape next (start + 2)
  end
let translate_class parser start =
  let chars = parser.chars in
  let length = parser.length in
  let cursor = ref (start + 1) in
  let negated = !cursor < length && chars.(!cursor) = 94 in
  if negated then incr cursor;
  let content = ref false in
  let accumulated = ref (empty_charset ()) in
  let ranges = ref [] in
  let previous : translation option ref = ref None in
  let finished : (translation * unit) option ref = ref None in
  while !cursor < length && !finished = None do
    let ch = chars.(!cursor) in
    if ch = 93 then begin
      if not !content then fail "empty character class";
      let final_charset =
        if negated then negate_charset !accumulated else !accumulated
      in
      finished := Some
        ({ t_next = !cursor + 1; t_charset = final_charset;
           t_matcher = { negated; dot = false; ranges = !ranges };
           t_single = None; t_boundary = false }, ())
    end else if ch = 45 && !previous <> None && !cursor + 1 < length &&
                chars.(!cursor + 1) <> 93 then begin
      let next_ch = chars.(!cursor + 1) in
      let high, new_cursor =
        if next_ch = 92 then begin
          let escaped = translate_escape parser (!cursor + 1) true in
          match escaped.t_single with
          | None -> fail "unsupported character class range"
          | Some value -> (value, escaped.t_next)
        end else (next_ch, !cursor + 2)
      in
      let low =
        match !previous with
        | Some previous -> (match previous.t_single with
            | None -> fail "unsupported character class range"
            | Some value -> value)
        | None -> fail "unsupported character class range"
      in
      if high < low then fail "invalid character class range";
      accumulated := add_range_charset !accumulated low high;
      ranges := (low, high) :: !ranges;
      previous := None;
      content := true;
      cursor := new_cursor
    end else begin
      let atom =
        if ch = 92 then translate_escape parser !cursor true
        else if ch = 91 then
          { t_next = !cursor + 1; t_charset = single_charset 91;
            t_matcher = single_matcher 91; t_single = Some 91; t_boundary = false }
        else
          { t_next = !cursor + 1; t_charset = single_charset ch;
            t_matcher = single_matcher ch; t_single = Some ch; t_boundary = false }
      in
      cursor := atom.t_next;
      accumulated := union_charset !accumulated atom.t_charset;
      ranges := atom.t_matcher.ranges @ !ranges;
      previous := Some atom;
      content := true
    end
  done;
  match !finished with
  | None -> fail "unterminated character class"
  | Some (translation, ()) -> translation
let parse_repeat chars start finish =
  let value = ref 0 in
  for position = start to finish - 1 do
    value := !value * 10 + (chars.(position) - 48);
    if !value > max_repeat then value := max_repeat + 1
  done;
  !value
let parse_quantifier parser start =
  let chars = parser.chars in
  let length = parser.length in
  let cursor = ref (start + 1) in
  let start_min = !cursor in
  while !cursor < length && is_ascii_digit chars.(!cursor) do incr cursor done;
  if !cursor = start_min then fail "invalid '{' quantifier";
  let minimum = parse_repeat chars start_min !cursor in
  let maximum = ref (Some minimum) in
  if !cursor < length && chars.(!cursor) = 44 then begin
    incr cursor;
    let start_max = !cursor in
    while !cursor < length && is_ascii_digit chars.(!cursor) do incr cursor done;
    maximum := if !cursor > start_max then Some (parse_repeat chars start_max !cursor)
      else None
  end;
  if !cursor >= length || chars.(!cursor) <> 125 then
    fail "unterminated '{' quantifier";
  if minimum > max_repeat ||
     (match !maximum with Some value -> value > max_repeat | None -> false) then
    fail "repeat count exceeds 1000";
  (match !maximum with
   | Some value when value < minimum -> fail "invalid repeat range"
   | _ -> ());
  (!cursor + 1, minimum, !maximum)
let consume_lazy parser index =
  if index < parser.length && parser.chars.(index) = 63 then index + 1
  else if index < parser.length && parser.chars.(index) = 43 then
    fail "possessive quantifiers are unsupported"
  else index
let parse_pattern pattern =
  let chars = decode_utf8 pattern in
  let parser = {
    chars; length = Array.length chars; index = 0;
    stack = [ { gs = new_group (); current = []; branches = [] } ];
    last = None;
  } in
  while parser.index < parser.length do
    let cp = parser.chars.(parser.index) in
    if cp = 92 then begin
      flush_atom parser;
      let escaped = translate_escape parser parser.index false in
      parser.index <- escaped.t_next;
      let kind =
        if escaped.t_boundary then Boundary false else Char escaped.t_matcher
      in
      let node = make_node kind in
      let info = { (new_atom escaped.t_charset) with nullable = escaped.t_boundary } in
      parser.last <- Some (node, info)
    end else if cp = 91 then begin
      flush_atom parser;
      let translated = translate_class parser parser.index in
      parser.index <- translated.t_next;
      let node = make_node (Char translated.t_matcher) in
      parser.last <- Some (node, new_atom translated.t_charset)
    end else if cp = 40 then begin
      flush_atom parser;
      if List.length parser.stack >= max_depth then fail "group nesting exceeds 32";
      if parser.index + 2 < parser.length &&
         parser.chars.(parser.index + 1) = 63 &&
         parser.chars.(parser.index + 2) = 58 then begin
        parser.index <- parser.index + 3
      end else if parser.index + 1 < parser.length &&
                  parser.chars.(parser.index + 1) = 63 then
        fail "unsupported regex syntax"
      else parser.index <- parser.index + 1;
      parser.stack <- { gs = new_group (); current = []; branches = [] } :: parser.stack
    end else if cp = 41 then begin
      if List.length parser.stack = 1 then fail "unbalanced ')'";
      flush_atom parser;
      let frame = List.hd parser.stack in
      parser.stack <- List.tl parser.stack;
      let current_node = make_sequence frame.current in
      let branches = current_node :: frame.branches in
      let node =
        match List.rev branches with
        | [ single ] -> single
        | nodes -> make_node (Alternation nodes)
      in
      let info = finish_group frame.gs in
      parser.index <- parser.index + 1;
      parser.last <- Some (node, info)
    end else if cp = 124 then begin
      flush_atom parser;
      let top = List.hd parser.stack in
      end_branch top.gs;
      top.gs.g_has_alternation <- true;
      if top.gs.g_nullable then top.gs.g_ambiguous <- true;
      top.gs.g_branch_first <- empty_charset ();
      top.gs.g_nullable <- true;
      top.gs.g_active <- empty_charset ();
      top.gs.g_overlap_count <- 0;
      top.branches <- make_sequence top.current :: top.branches;
      top.current <- [];
      parser.index <- parser.index + 1
    end else if cp = 42 || cp = 43 || cp = 63 then begin
      let node, info =
        match parser.last with
        | None -> fail "quantifier has no target"
        | Some value -> value
      in
      let minimum, maximum =
        if cp = 42 then (0, None) else if cp = 43 then (1, None) else (0, Some 1)
      in
      parser.index <- parser.index + 1;
      parser.index <- consume_lazy parser parser.index;
      parser.last <- None;
      let repeated = make_node (Repeat (node, minimum, maximum)) in
      let top = List.hd parser.stack in
      if cp = 63 then
        add_unquantified top.gs { info with nullable = true }
      else add_variable top.gs info;
      top.current <- repeated :: top.current
    end else if cp = 123 then begin
      let node, info =
        match parser.last with
        | None -> fail "quantifier has no target"
        | Some value -> value
      in
      let next, minimum, maximum = parse_quantifier parser parser.index in
      parser.index <- consume_lazy parser next;
      parser.last <- None;
      let repeated = make_node (Repeat (node, minimum, maximum)) in
      let top = List.hd parser.stack in
      (match maximum with
       | Some value when value <= 1 ->
           let updated =
             if minimum = 0 then { info with nullable = true } else info
           in
           add_unquantified top.gs updated
       | _ -> add_variable top.gs info);
      top.current <- repeated :: top.current
    end else if cp = 94 then begin
      flush_atom parser;
      let top = List.hd parser.stack in
      top.current <- make_node StartAnchor :: top.current;
      parser.index <- parser.index + 1
    end else if cp = 36 then begin
      flush_atom parser;
      let top = List.hd parser.stack in
      top.current <- make_node EndAnchor :: top.current;
      parser.index <- parser.index + 1
    end else if cp = 46 then begin
      flush_atom parser;
      let node = make_node (Char { negated = false; dot = true; ranges = [] }) in
      parser.last <- Some (node, new_atom (dot_charset ()));
      parser.index <- parser.index + 1
    end else if cp = 93 then fail "unmatched ']'"
    else begin
      flush_atom parser;
      let node = make_node (Char (single_matcher cp)) in
      parser.last <- Some (node, new_atom (single_charset cp));
      parser.index <- parser.index + 1
    end
  done;
  flush_atom parser;
  if List.length parser.stack <> 1 then fail "unbalanced '('";
  let root = List.hd parser.stack in
  let node = make_sequence root.current in
  match root.branches with
  | [] -> node
  | branches ->
      (match List.rev (node :: branches) with
       | [ single ] -> single
       | nodes -> make_node (Alternation nodes))
let validate_pattern pattern =
  ignore (parse_pattern pattern)
let normalize_positions values = List.sort_uniq compare values
let is_ascii_word cp =
  (cp >= 48 && cp <= 57) || (cp >= 65 && cp <= 90) ||
  (cp >= 97 && cp <= 122) || cp = 95
let matches pattern input =
  if String.length input > 4096 then raise (Schema_error "pattern input exceeds limit");
  let root = parse_pattern pattern in
  let codepoints = decode_input input in
  let length = Array.length codepoints in
  let memo : (int * int, int list) Hashtbl.t = Hashtbl.create 64 in
  let rec match_node node position =
    let key = (node.nid, position) in
    match Hashtbl.find_opt memo key with
    | Some result -> result
    | None ->
        let result = compute_node node position in
        Hashtbl.add memo key result;
        result
  and compute_node node position =
    match node.kind with
    | Empty -> [ position ]
    | Char matcher ->
        if position < length && matcher_matches matcher codepoints.(position)
        then [ position + 1 ] else []
    | StartAnchor -> if position = 0 then [ position ] else []
    | EndAnchor -> if position = length then [ position ] else []
    | Boundary negate ->
        let before = position > 0 && is_ascii_word codepoints.(position - 1) in
        let after = position < length && is_ascii_word codepoints.(position) in
        let is_boundary = before <> after in
        if is_boundary <> negate then [ position ] else []
    | Concat children ->
        List.fold_left (fun positions child ->
          if positions = [] then []
          else
            normalize_positions
              (List.concat_map (fun p -> match_node child p) positions))
          [ position ] children
    | Alternation children ->
        normalize_positions (List.concat_map
          (fun child -> match_node child position) children)
    | Repeat (child, minimum, maximum) ->
        let results = ref (if minimum = 0 then [ position ] else []) in
        let current = ref [ position ] in
        let count = ref 0 in
        let done_ = ref false in
        while not !done_ do
          let within_max =
            match maximum with Some limit -> !count < limit | None -> true
          in
          if not within_max then done_ := true
          else begin
            let next = normalize_positions
              (List.concat_map (fun p -> match_node child p) !current) in
            if next = [] then done_ := true
            else begin
              incr count;
              if !count >= minimum then
                results := normalize_positions (next @ !results);
              match maximum with
              | Some limit when !count >= limit -> done_ := true
              | _ ->
                  if next = !current then begin
                    if !count < minimum then
                      results := normalize_positions (next @ !results);
                    done_ := true
                  end else current := next
            end
          end
        done;
        normalize_positions !results
  in
  let rec search start =
    if start > length then false
    else if match_node root start <> [] then true
    else search (start + 1)
  in
  search 0
