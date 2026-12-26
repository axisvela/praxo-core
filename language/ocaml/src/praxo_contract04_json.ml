open Praxo_core

type json = Praxo_core.json

exception Parse_error of string

let max_input_bytes = 1_048_576
let max_depth = 128
let max_portable_int = 2_147_483_647
let max_exact_json_int = 9_007_199_254_740_991.0

let is_space = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false
let is_digit c = c >= '0' && c <= '9'
let is_hex c =
  is_digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')

let hex_value c =
  if is_digit c then Char.code c - Char.code '0'
  else if c >= 'a' && c <= 'f' then Char.code c - Char.code 'a' + 10
  else Char.code c - Char.code 'A' + 10

let utf8_of_codepoint cp =
  let buffer = Buffer.create 4 in
  if cp < 0x80 then Buffer.add_char buffer (Char.chr cp)
  else if cp < 0x800 then begin
    Buffer.add_char buffer (Char.chr (0xc0 lor (cp lsr 6)));
    Buffer.add_char buffer (Char.chr (0x80 lor (cp land 0x3f)))
  end else if cp < 0x10000 then begin
    Buffer.add_char buffer (Char.chr (0xe0 lor (cp lsr 12)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buffer (Char.chr (0x80 lor (cp land 0x3f)))
  end else begin
    Buffer.add_char buffer (Char.chr (0xf0 lor (cp lsr 18)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((cp lsr 12) land 0x3f)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buffer (Char.chr (0x80 lor (cp land 0x3f)))
  end;
  Buffer.contents buffer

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

let utf8_length text =
  let length = String.length text in
  let rec loop index count =
    if index >= length then count
    else
      let first = Char.code text.[index] in
      let width =
        if first < 0x80 then 1
        else if first >= 0xc2 && first <= 0xdf then 2
        else if first >= 0xe0 && first <= 0xef then 3
        else if first >= 0xf0 && first <= 0xf4 then 4
        else 1
      in
      loop (index + width) (count + 1)
  in
  loop 0 0

let run_parser text =
  if String.length text > max_input_bytes then
    raise (Parse_error "CONFIG_JSON_TOO_LARGE");
  if not (valid_utf8 text) then
    raise (Parse_error "CONFIG_JSON_INVALID_UTF8");
  let n = String.length text in
  let pos = ref 0 in
  let top_raws : (string * string) list ref = ref [] in
  let fail code = raise (Parse_error code) in
  let skip () = while !pos < n && is_space text.[!pos] do incr pos done in
  let expect ch =
    skip ();
    if !pos >= n || text.[!pos] <> ch then fail "CONFIG_JSON_INVALID";
    incr pos
  in
  let read_hex4 () =
    if !pos + 4 > n then fail "CONFIG_JSON_INVALID";
    let v = ref 0 in
    for _ = 1 to 4 do
      if not (is_hex text.[!pos]) then fail "CONFIG_JSON_INVALID";
      v := (!v lsl 4) lor hex_value text.[!pos];
      incr pos
    done;
    !v
  in
  let parse_string () =
    skip ();
    if !pos >= n || text.[!pos] <> '"' then fail "CONFIG_JSON_INVALID";
    incr pos;
    let buf = Buffer.create 16 in
    let rec loop () =
      if !pos >= n then fail "CONFIG_JSON_INVALID";
      let c = text.[!pos] in
      incr pos;
      if c = '"' then ()
      else if c = '\\' then begin
        if !pos >= n then fail "CONFIG_JSON_INVALID";
        let e = text.[!pos] in
        incr pos;
        (match e with
         | '"' | '\\' | '/' -> Buffer.add_char buf e
         | 'b' -> Buffer.add_char buf '\b'
         | 'f' -> Buffer.add_char buf '\012'
         | 'n' -> Buffer.add_char buf '\n'
         | 'r' -> Buffer.add_char buf '\r'
         | 't' -> Buffer.add_char buf '\t'
         | 'u' ->
             let cp = read_hex4 () in
             if cp >= 0xd800 && cp <= 0xdbff then begin
               if !pos + 1 >= n || text.[!pos] <> '\\' || text.[!pos + 1] <> 'u' then
                 fail "CONFIG_JSON_INVALID";
               pos := !pos + 2;
               let low = read_hex4 () in
               if low < 0xdc00 || low > 0xdfff then fail "CONFIG_JSON_INVALID";
               Buffer.add_string buf
                 (utf8_of_codepoint (0x10000 + ((cp - 0xd800) lsl 10) + low - 0xdc00))
             end else if cp >= 0xdc00 && cp <= 0xdfff then fail "CONFIG_JSON_INVALID"
             else Buffer.add_string buf (utf8_of_codepoint cp)
         | _ -> fail "CONFIG_JSON_INVALID");
        loop ()
      end else if Char.code c < 32 then fail "CONFIG_JSON_INVALID"
      else begin Buffer.add_char buf c; loop () end
    in
    loop ();
    Buffer.contents buf
  in
  let parse_number () =
    skip ();
    let start = !pos in
    if !pos < n && text.[!pos] = '-' then incr pos;
    if !pos >= n then fail "CONFIG_JSON_INVALID";
    if text.[!pos] = '0' then begin
      incr pos;
      if !pos < n && is_digit text.[!pos] then fail "CONFIG_JSON_INVALID"
    end else if text.[!pos] >= '1' && text.[!pos] <= '9' then
      while !pos < n && is_digit text.[!pos] do incr pos done
    else fail "CONFIG_JSON_INVALID";
    let is_float = ref false in
    if !pos < n && text.[!pos] = '.' then begin
      is_float := true;
      incr pos;
      if !pos >= n || not (is_digit text.[!pos]) then fail "CONFIG_JSON_INVALID";
      while !pos < n && is_digit text.[!pos] do incr pos done
    end;
    if !pos < n && (text.[!pos] = 'e' || text.[!pos] = 'E') then begin
      is_float := true;
      incr pos;
      if !pos < n && (text.[!pos] = '+' || text.[!pos] = '-') then incr pos;
      if !pos >= n || not (is_digit text.[!pos]) then fail "CONFIG_JSON_INVALID";
      while !pos < n && is_digit text.[!pos] do incr pos done
    end;
    let raw = String.sub text start (!pos - start) in
    match float_of_string_opt raw with
    | Some v when classify_float v <> FP_nan && classify_float v <> FP_infinite ->
        if not !is_float && abs_float v > max_exact_json_int then
          fail "CONFIG_JSON_INVALID";
        Number v
    | _ -> fail "CONFIG_JSON_INVALID"
  in
  let rec value depth =
    if depth > max_depth then fail "CONFIG_JSON_TOO_DEEP";
    skip ();
    if !pos >= n then fail "CONFIG_JSON_INVALID";
    match text.[!pos] with
    | '{' ->
        incr pos;
        skip ();
        if !pos < n && text.[!pos] = '}' then begin incr pos; Object [] end
        else begin
          let fields = ref [] and raws = ref [] and seen = Hashtbl.create 8 in
          let rec members () =
            let key = parse_string () in
            if Hashtbl.mem seen key then fail "CONFIG_JSON_DUPLICATE_KEY";
            Hashtbl.add seen key ();
            expect ':';
            skip ();
            let vstart = !pos in
            let item = value (depth + 1) in
            if depth = 1 then
              raws := (key, String.sub text vstart (!pos - vstart)) :: !raws;
            fields := (key, item) :: !fields;
            skip ();
            if !pos < n && text.[!pos] = ',' then begin incr pos; members () end
            else if !pos < n && text.[!pos] = '}' then incr pos
            else fail "CONFIG_JSON_INVALID"
          in
          members ();
          if depth = 1 then top_raws := List.rev !raws;
          Object (List.rev !fields)
        end
    | '[' ->
        incr pos;
        skip ();
        if !pos < n && text.[!pos] = ']' then begin incr pos; Array [] end
        else begin
          let items = ref [] in
          let rec elements () =
            items := value (depth + 1) :: !items;
            skip ();
            if !pos < n && text.[!pos] = ',' then begin incr pos; elements () end
            else if !pos < n && text.[!pos] = ']' then incr pos
            else fail "CONFIG_JSON_INVALID"
          in
          elements ();
          Array (List.rev !items)
        end
    | '"' -> String (parse_string ())
    | 't' ->
        if !pos + 4 <= n && String.sub text !pos 4 = "true" then begin
          pos := !pos + 4; Bool true
        end else fail "CONFIG_JSON_INVALID"
    | 'f' ->
        if !pos + 5 <= n && String.sub text !pos 5 = "false" then begin
          pos := !pos + 5; Bool false
        end else fail "CONFIG_JSON_INVALID"
    | 'n' ->
        if !pos + 4 <= n && String.sub text !pos 4 = "null" then begin
          pos := !pos + 4; Null
        end else fail "CONFIG_JSON_INVALID"
    | '-' | '0' .. '9' -> parse_number ()
    | _ -> fail "CONFIG_JSON_INVALID"
  in
  let result = value 1 in
  skip ();
  if !pos <> n then fail "CONFIG_JSON_TRAILING";
  result, !top_raws

let parse_any text = fst (run_parser text)

let parse_text text =
  try Ok (parse_any text) with Parse_error code -> Error code

let parse_object_traced text =
  try
    let value, raws = run_parser text in
    match value with
    | Object _ -> Ok (value, raws)
    | _ -> Error "CONFIG_JSON_NOT_OBJECT"
  with Parse_error code -> Error code

let parse_object text =
  match parse_object_traced text with
  | Ok (value, _) -> Ok value
  | Error code -> Error code

let field key = function Object fields -> List.assoc_opt key fields | _ -> None
let string_field key value =
  match field key value with Some (String s) -> Some s | _ -> None
let bool_field key value =
  match field key value with Some (Bool b) -> Some b | _ -> None
let number_field key value =
  match field key value with Some (Number n) -> Some n | _ -> None
let array_field key value =
  match field key value with Some (Array items) -> items | _ -> []
let object_fields = function Object fields -> fields | _ -> []
let is_object = function Object _ -> true | _ -> false
let is_array = function Array _ -> true | _ -> false
let is_null = function Null -> true | _ -> false
let is_bool = function Bool _ -> true | _ -> false
let is_string = function String _ -> true | _ -> false

let non_negative_portable_int = function
  | Number n when classify_float n <> FP_nan && classify_float n <> FP_infinite ->
      if Float.is_integer n && n >= 0.0 && n <= float_of_int max_portable_int then
        Some (int_of_float n)
      else None
  | _ -> None

let portable_int value =
  match non_negative_portable_int value with Some _ as found -> found | None -> None

let positive_portable_int value =
  match non_negative_portable_int value with
  | Some n when n >= 1 -> Some n
  | _ -> None

let encode = Praxo_core.encode_json
let json_equal = Praxo_core.json_equal

let contains_substring text needle =
  let tl = String.length text and nl = String.length needle in
  if nl = 0 then true
  else
    let rec loop i =
      if i + nl > tl then false
      else if String.sub text i nl = needle then true
      else loop (i + 1)
    in
    loop 0

let replace_all text old replacement =
  if old = "" then text
  else
    let buffer = Buffer.create (String.length text) in
    let tl = String.length text and ol = String.length old in
    let rec loop index =
      if index >= tl then ()
      else if index + ol <= tl && String.sub text index ol = old then begin
        Buffer.add_string buffer replacement;
        loop (index + ol)
      end else begin
        Buffer.add_char buffer text.[index];
        loop (index + 1)
      end
    in
    loop 0;
    Buffer.contents buffer

let string_list items =
  let rec loop acc = function
    | [] -> Some (List.rev acc)
    | String s :: rest -> loop (s :: acc) rest
    | _ -> None
  in
  loop [] items

let unique_strings values =
  let rec loop seen = function
    | [] -> true
    | x :: rest -> not (List.mem x seen) && loop (x :: seen) rest
  in
  loop [] values

let mapping value = if is_object value then value else Object []
let sequence value = match value with Array items -> items | _ -> []
