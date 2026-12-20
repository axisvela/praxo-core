open Praxo_types

let max_repeat = 1000
let max_depth = 32
let max_overlap = 3

let fail message = raise (Schema_error message)

type charset = { bits : bool array; non_ascii : bool }

let empty_charset () = { bits = Array.make 256 false; non_ascii = false }

let single_charset cp =
  let bits = Array.make 256 false in
  if cp < 256 then bits.(cp) <- true;
  { bits; non_ascii = cp >= 256 }

let predicate_charset chars negated =
  let bits = Array.make 256 false in
  String.iter (fun c -> bits.(Char.code c) <- true) chars;
  if negated then Array.iteri (fun i bit -> bits.(i) <- not bit) bits;
  { bits; non_ascii = negated }

let dot_charset () =
  let bits = Array.init 256 (fun i -> i <> 10) in
  { bits; non_ascii = true }

let union_charset left right =
  { bits = Array.init 256 (fun i -> left.bits.(i) || right.bits.(i));
    non_ascii = left.non_ascii || right.non_ascii }

let overlaps_charset left right =
  if left.non_ascii && right.non_ascii then true
  else
    let rec loop index =
      if index >= 256 then false
      else if left.bits.(index) && right.bits.(index) then true
      else loop (index + 1)
    in
    loop 0

let add_range_charset set low high =
  if high < low then fail "invalid character class range";
  let bits = Array.copy set.bits in
  let finish = min high 255 in
  if low < 256 then
    for code = low to finish do bits.(code) <- true done;
  { bits; non_ascii = set.non_ascii || high >= 256 }

let negate_charset set =
  { bits = Array.init 256 (fun i -> not set.bits.(i)); non_ascii = true }

type char_matcher = { negated : bool; dot : bool; ranges : (int * int) list }

let single_matcher cp = { negated = false; dot = false; ranges = [ (cp, cp) ] }
let empty_matcher = { negated = false; dot = false; ranges = [] }

let matcher_matches matcher cp =
  if matcher.dot then cp <> 10
  else
    let inside =
      List.exists (fun (low, high) -> cp >= low && cp <= high) matcher.ranges
    in
    if matcher.negated then not inside else inside

type atom_info = {
  charset : charset;
  first : charset;
  nullable : bool;
  has_variable : bool;
  inner_overlap : bool;
  ambiguous : bool;
  active : charset option;
  overlap_count : int;
  group : bool;
}

let new_atom charset =
  { charset; first = charset; nullable = false; has_variable = false;
    inner_overlap = false; ambiguous = false; active = None;
    overlap_count = 0; group = false }

type group_state = {
  mutable g_first : charset;
  mutable g_branch_first : charset;
  mutable g_all_chars : charset;
  mutable g_nullable : bool;
  mutable g_any_nullable : bool;
  mutable g_has_alternation : bool;
  mutable g_ambiguous : bool;
  mutable g_has_variable : bool;
  mutable g_inner_overlap : bool;
  mutable g_active : charset;
  mutable g_overlap_count : int;
}

let new_group () =
  let empty = empty_charset () in
  { g_first = empty; g_branch_first = empty; g_all_chars = empty;
    g_nullable = true; g_any_nullable = false; g_has_alternation = false;
    g_ambiguous = false; g_has_variable = false; g_inner_overlap = false;
    g_active = empty; g_overlap_count = 0 }

let note_branch_first state chars =
  if state.g_nullable then begin
    if state.g_has_alternation && overlaps_charset state.g_first chars then
      state.g_ambiguous <- true;
    state.g_branch_first <- union_charset state.g_branch_first chars
  end

let end_branch state =
  if state.g_nullable then state.g_any_nullable <- true;
  state.g_first <- union_charset state.g_first state.g_branch_first

let add_unquantified state atom =
  note_branch_first state atom.first;
  state.g_all_chars <- union_charset state.g_all_chars atom.charset;
  state.g_has_variable <- state.g_has_variable || atom.has_variable;
  (match atom.active with
   | None -> ()
   | Some atom_active ->
       if not atom.nullable && not (overlaps_charset state.g_active atom.first)
       then begin
         state.g_active <- atom_active;
         state.g_overlap_count <- atom.overlap_count
       end else if overlaps_charset state.g_active atom_active then begin
         state.g_active <- union_charset state.g_active atom_active;
         state.g_overlap_count <- max state.g_overlap_count atom.overlap_count
       end else begin
         state.g_active <- atom_active;
         state.g_overlap_count <- atom.overlap_count
       end;
       if state.g_overlap_count > max_overlap then
         fail "excessive overlapping variable quantifiers");
  state.g_nullable <- atom.nullable

let add_variable state atom =
  if atom.group then begin
    if atom.nullable then fail "quantified group can match empty";
    if atom.has_variable && atom.inner_overlap then
      fail "nested overlapping variable quantifiers are unsupported";
    if atom.ambiguous then
      fail "ambiguous quantified alternation is unsupported"
  end;
  let chars = if atom.group && atom.has_variable then atom.first else atom.charset in
  note_branch_first state chars;
  state.g_all_chars <- union_charset state.g_all_chars atom.charset;
  state.g_has_variable <- true;
  state.g_inner_overlap <- state.g_inner_overlap ||
    overlaps_charset state.g_branch_first chars;
  if atom.group && atom.has_variable && not (overlaps_charset state.g_active chars)
  then begin
    state.g_active <- empty_charset ();
    state.g_overlap_count <- 0
  end;
  if overlaps_charset state.g_active chars then begin
    state.g_active <- union_charset state.g_active chars;
    state.g_overlap_count <- state.g_overlap_count + 1
  end else begin
    state.g_active <- chars;
    state.g_overlap_count <- 1
  end;
  if state.g_overlap_count > max_overlap then
    fail "excessive overlapping variable quantifiers";
  state.g_nullable <- false

let finish_group state =
  end_branch state;
  { charset = state.g_all_chars; first = state.g_first;
    nullable = state.g_any_nullable; has_variable = state.g_has_variable;
    inner_overlap = state.g_inner_overlap; ambiguous = state.g_ambiguous;
    active = Some state.g_active; overlap_count = state.g_overlap_count;
    group = true }

type node_kind =
  | Empty
  | Char of char_matcher
  | StartAnchor
  | EndAnchor
  | Boundary of bool
  | Concat of node list
  | Alternation of node list
  | Repeat of node * int * int option

and node = { nid : int; kind : node_kind }

let next_node_id = ref 0
let make_node kind =
  incr next_node_id;
  { nid = !next_node_id; kind }

let decode_input text =
  let length = String.length text in
  let codepoints = ref [] in
  let index = ref 0 in
  let step = ref true in
  while !index < length && !step do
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
      if extra < 0 || !index + extra >= length then step := false
      else begin
        let value = ref initial in
        let valid = ref true in
        for offset = 1 to extra do
          let byte = Char.code text.[!index + offset] in
          if byte land 0xc0 <> 0x80 then valid := false;
          value := (!value lsl 6) lor (byte land 0x3f)
        done;
        if not !valid || !value < minimum || !value > 0x10ffff ||
           (!value >= 0xd800 && !value <= 0xdfff) then step := false
        else begin
          codepoints := !value :: !codepoints;
          index := !index + extra + 1
        end
      end
    end
  done;
  if not !step then raise (Schema_error "invalid UTF-8 data");
  Array.of_list (List.rev !codepoints)
