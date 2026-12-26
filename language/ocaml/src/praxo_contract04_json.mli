type json = Praxo_core.json

exception Parse_error of string

val max_input_bytes : int
val max_depth : int
val valid_utf8 : string -> bool
val utf8_length : string -> int

val parse_any : string -> json
val parse_text : string -> (json, string) result
val parse_object : string -> (json, string) result
val parse_object_traced : string -> (json * (string * string) list, string) result

val field : string -> json -> json option
val string_field : string -> json -> string option
val bool_field : string -> json -> bool option
val number_field : string -> json -> float option
val array_field : string -> json -> json list
val object_fields : json -> (string * json) list
val is_object : json -> bool
val is_array : json -> bool
val is_null : json -> bool
val is_bool : json -> bool
val is_string : json -> bool
val portable_int : json -> int option
val positive_portable_int : json -> int option
val non_negative_portable_int : json -> int option

val encode : json -> string
val json_equal : json -> json -> bool
val contains_substring : string -> string -> bool
val replace_all : string -> string -> string -> string
val string_list : json list -> string list option
val unique_strings : string list -> bool
val mapping : json -> json
val sequence : json -> json list
