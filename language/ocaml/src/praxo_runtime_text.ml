open Praxo_types
open Praxo_json
open Praxo_schema
open Praxo_message
open Praxo_provider_util

let is_alpha character =
  (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z')

let is_email_local character =
  is_alpha character || is_digit character ||
  List.mem character ['.'; '_'; '%'; '+'; '-']

let is_domain_character character =
  is_alpha character || is_digit character || List.mem character ['.'; '-']

let pii_redact text =
  let n = String.length text in
  let buffer = Buffer.create n in
  let rec email i =
    if i >= n then ()
    else if text.[i] = '@' then begin
      let start = ref i in
      while !start > 0 && is_email_local text.[!start - 1] do decr start done;
      let ending = ref (i + 1) in
      while !ending < n && is_domain_character text.[!ending] do incr ending done;
      let domain = String.sub text (i + 1) (!ending - i - 1) in
      let dot = try Some (String.rindex domain '.') with Not_found -> None in
      let valid = match dot with
        | Some position when position > 0 && String.length domain - position - 1 >= 2 ->
            let tld = String.sub domain (position + 1) (String.length domain - position - 1) in
            String.for_all is_alpha tld
        | _ -> false
      in
      if valid then begin
        let remove = i - !start in
        Buffer.truncate buffer (Buffer.length buffer - remove);
        Buffer.add_string buffer "[REDACTED:email]";
        email !ending
      end else begin
        Buffer.add_char buffer text.[i];
        email (i + 1)
      end
    end else begin
      Buffer.add_char buffer text.[i];
      email (i + 1)
    end
  in
  email 0;
  let first = Buffer.contents buffer in
  let buffer = Buffer.create (String.length first) in
  let rec ssn i =
    if i >= String.length first then ()
    else if i + 11 <= String.length first && is_digit first.[i] && is_digit first.[i+1] &&
            is_digit first.[i+2] && first.[i+3] = '-' && is_digit first.[i+4] &&
            is_digit first.[i+5] && first.[i+6] = '-' && is_digit first.[i+7] &&
            is_digit first.[i+8] && is_digit first.[i+9] && is_digit first.[i+10] then begin
      Buffer.add_string buffer "[REDACTED:ssn]";
      ssn (i + 11)
    end else begin
      Buffer.add_char buffer first.[i];
      ssn (i + 1)
    end
  in
  ssn 0;
  let second = Buffer.contents buffer in
  let buffer = Buffer.create (String.length second) in
  let credit_card_at start =
    let index = ref start in
    let valid = ref true in
    for group = 0 to 3 do
      if group > 0 && !index < String.length second && List.mem second.[!index] [' '; '-'] then incr index;
      for _ = 0 to 3 do
        if !index >= String.length second || not (is_digit second.[!index]) then valid := false
        else incr index
      done
    done;
    if !valid then !index else start
  in
  let rec card i =
    if i >= String.length second then ()
    else
      let ending = credit_card_at i in
      if ending > i then begin
        Buffer.add_string buffer "[REDACTED:credit_card]";
        card ending
      end else begin
        Buffer.add_char buffer second.[i];
        card (i + 1)
      end
  in
  card 0;
  Buffer.contents buffer

let rec redact_value value =
  match value with
  | String text -> String (pii_redact text)
  | Array items -> Array (List.map redact_value items)
  | Object fields -> Object (List.map (fun (key, item) -> (key, redact_value item)) fields)
  | other -> other

let redact_event_value value =
  let nodes = ref 1 in
  let rec walk depth item =
    if depth > 32 then
      raise_core "POLICY_ERROR" "pii: event data exceeds redaction max depth";
    if depth > 0 then begin
      incr nodes;
      if !nodes > 4096 then
        raise_core "POLICY_ERROR" "pii: event data exceeds redaction max nodes"
    end;
    match item with
    | String text ->
        if String.length text > 1 lsl 20 then
          raise_core "POLICY_ERROR"
            "pii: event data exceeds redaction max string size";
        String (pii_redact text)
    | Array items -> Array (List.map (walk (depth + 1)) items)
    | Object fields ->
        Object (List.map (fun (key, value) ->
          (key, walk (depth + 1) value)) fields)
    | other -> other
  in
  walk 0 value

let extract_json text =
  let value = String.trim text in
  let value =
    if starts_with "```" value then
      let value = match String.index_opt value '\n' with
        | Some index -> String.sub value (index + 1) (String.length value - index - 1)
        | None -> value
      in
      match String.rindex_opt value '`' with
      | Some _ ->
          let rec find_close index =
            if index < 0 then 0
            else if index >= 2 && String.sub value (index - 2) 3 = "```" then index - 2
            else find_close (index - 1)
          in
          String.trim (String.sub value 0 (find_close (String.length value - 1)))
      | None -> String.trim value
    else value
  in
  let object_start = String.index_opt value '{' in
  let array_start = String.index_opt value '[' in
  let start = match object_start, array_start with
    | Some a, Some b -> Some (min a b)
    | Some a, None -> Some a
    | None, Some b -> Some b
    | None, None -> None
  in
  match start with
  | None -> None
  | Some index -> (try Some (parse_json (String.sub value index (String.length value - index))) with _ -> None)

let structured_output schema max_repairs repairer = {
  output_schema = schema;
  max_repairs;
  repairer;
}

let structured_apply config text =
  let rec attempt count output =
    let valid = match extract_json output with
      | Some value -> validate_schema config.output_schema value = []
      | None -> false
    in
    if valid then (Some output, "")
    else if count = config.max_repairs then (None, "AGENT_STRUCTURED_OUTPUT")
    else match config.repairer with
      | None -> (None, "AGENT_STRUCTURED_OUTPUT")
      | Some repair ->
          let repaired = repair output in
          if String.trim repaired = "" then (None, "AGENT_STRUCTURED_OUTPUT")
          else attempt (count + 1) repaired
  in
  attempt 0 text

