open Praxo_types
open Praxo_correlation_types

let product_types = [
  ("nomivela", [
    ("registryAgent", "registryAgent"); ("namespace", "namespace");
    ("instance", "instance"); ("evidence", "external")]);
  ("eidovela", [("verifiedContext", "principal")]);
  ("symbivela", [("approval", "approval"); ("humanDecision", "humanDecision")]);
  ("rheovela", [("process", "process"); ("event", "event")]);
  ("aegivela", [
    ("policyEvaluation", "policyEvaluation"); ("policyDecision", "policyDecision");
    ("approval", "approval"); ("grant", "grant"); ("evidence", "external")]);
  ("harmovela", [("envelope", "correlation"); ("event", "event")]);
  ("kelivela", [("sandbox", "sandbox"); ("operation", "operation")]);
  ("ontovela", [
    ("twin", "twin"); ("assertion", "assertion"); ("snapshot", "snapshot");
    ("effect", "effect"); ("receipt", "receipt")])
]

let record_object label value =
  if not (is_object value) then raise_invalid (label ^ " must be an object");
  value

let text_field record key label =
  match lookup_field key record with
  | Some (String text)
    when String.length text > 0 && text = trim_space text && not (has_control text) -> text
  | _ -> raise_invalid (label ^ " must be a non-empty trimmed string")

let map_ref product_value kind_value record_value trusted =
  let product = match product_value with
    | String text -> text
    | _ -> raise_invalid "unknown product" in
  let mapping = match List.assoc_opt product product_types with
    | Some entries -> entries
    | None -> raise_invalid ("unknown product: " ^ product) in
  let kind, core_type = match kind_value with
    | String text ->
        (match List.assoc_opt text mapping with
         | Some core -> (text, core)
         | None -> raise_invalid ("unknown " ^ product ^ " mapping kind: " ^ text))
    | _ -> raise_invalid ("unknown " ^ product ^ " mapping kind") in
  ignore kind;
  let record = record_object "product record" record_value in
  let identifier = text_field record "id" "id" in
  let version_fields = match lookup_field "version" record with
    | None -> []
    | Some _ -> [("version", String (text_field record "version" "version"))] in
  let verified = match lookup_field "verified" record with
    | None -> false
    | Some (Bool flag) -> flag
    | _ -> raise_invalid "verified must be boolean" in
  let effective = if trusted then verified else false in
  let fields = [("source", String product); ("type", String core_type);
                ("id", String identifier)] @ version_fields @
               [("verified", Bool effective)] in
  validate_ref (Object fields) (Some [core_type]) (not trusted)

let map_nomivela_evidence record_value =
  let record = record_object "NOMIVELA evidence" record_value in
  let source = text_field record "source" "evidence source" in
  let correlation_id = text_field record "correlationId" "evidence correlationId" in
  let evidence_value = match lookup_field "id" record with
    | Some (String _ as value) when json_truthy value -> value
    | Some value when json_truthy value -> raise_invalid "NOMIVELA evidence id must be a string"
    | _ -> String (source ^ ":" ^ correlation_id) in
  let version_fields = match lookup_field "version" record with
    | Some value -> [("version", value)]
    | None -> [] in
  map_ref (String "nomivela") (String "evidence")
    (Object (("id", evidence_value) :: version_fields)) false

let map_eidovela_context record_value profile_value =
  let record = record_object "EIDOVELA verified context" record_value in
  let profile = match profile_value with
    | String text when text = "v2" || text = "v3" -> text
    | _ -> raise_invalid "EIDOVELA profile must be v2 or v3" in
  let issuer = text_field record "issuer" "EIDOVELA issuer" in
  let subject_id = match lookup_field "subjectRef" record with
    | Some (Object _ as subject) -> text_field subject "id" "EIDOVELA subjectRef.id"
    | Some (String _) -> text_field record "subjectRef" "EIDOVELA subjectRef"
    | _ -> raise_invalid "EIDOVELA verified context requires subjectRef" in
  let namespace =
    if profile = "v3" then begin
      if has_field "tenant_id" record then
        raise_invalid "EIDOVELA v3 uses namespace, not legacy tenant_id";
      Some (text_field record "namespace" "EIDOVELA v3 namespace")
    end else None in
  let ns_text = match namespace with Some value -> value | None -> "-" in
  let composite = issuer ^ ":" ^ ns_text ^ ":" ^ subject_id in
  let verified_raw = match lookup_field "verified" record with Some item -> item | None -> Bool false in
  let inner = Object [
    ("id", String composite);
    ("version", String profile);
    ("verified", verified_raw)
  ] in
  let principal = map_ref (String "eidovela") (String "verifiedContext") inner false in
  let base = [
    ("profile", String profile);
    ("issuer", String issuer);
    ("principalRef", principal);
    ("namespace", match namespace with Some ns -> String ns | None -> Null)
  ] in
  let extra =
    if profile = "v2" && has_field "tenant_id" record then
      match lookup_field "tenant_id" record with
      | Some (String raw) when trim_space raw <> "" -> [("rawTenantClaim", String raw)]
      | _ -> raise_invalid "EIDOVELA raw tenant_id invalid"
    else [] in
  Object (base @ extra)

let map_symbivela_record record_value =
  let record = record_object "SYMBIVELA record" record_value in
  let map_identifier primary kind =
    let identifier = match lookup_field primary record with
      | Some value when json_truthy value -> value
      | _ -> match lookup_field "id" record with Some value -> value | None -> Null in
    let version_fields = match lookup_field "version" record with
      | Some value -> [("version", value)]
      | None -> [] in
    map_ref (String "symbivela") (String kind)
      (Object (("id", identifier) :: version_fields)) false in
  match lookup_field "kind" record with
  | Some (String "approval") -> map_identifier "approval_id" "approval"
  | Some (String "humanDecision") -> map_identifier "decision_id" "humanDecision"
  | _ -> raise_invalid "unknown SYMBIVELA mapping kind"

let map_rheovela_record record_value =
  let record = record_object "RHEOVELA record" record_value in
  let ref_value = match lookup_field "kind" record with
    | Some (String "process") ->
        let identifier = match lookup_field "stream_id" record with
          | Some value when json_truthy value -> value
          | _ -> match lookup_field "id" record with Some value -> value | None -> Null in
        map_ref (String "rheovela") (String "process")
          (Object [("id", identifier)]) false
    | Some (String "event") ->
        let identifier = text_field record "id" "id" in
        map_ref (String "rheovela") (String "event")
          (Object [("id", String identifier)]) false
    | _ -> raise_invalid "unknown RHEOVELA mapping kind" in
  Object [("ref", ref_value); ("orderingAuthority", String "rheovela")]

let map_aegivela_record record_value =
  let record = record_object "AEGIVELA record" record_value in
  let kind = text_field record "kind" "kind" in
  if not (List.mem kind ["policyEvaluation"; "policyDecision"; "approval"; "grant"; "evidence"]) then
    raise_invalid "unknown AEGIVELA mapping kind";
  let identifier = match lookup_field "id" record with Some item -> item | None -> Null in
  let version_fields = match lookup_field "version" record with
    | Some value -> [("version", value)]
    | None -> [] in
  let ref_value = map_ref (String "aegivela") (String kind)
    (Object (("id", identifier) :: version_fields)) false in
  Object [("ref", ref_value)]

let map_harmovela_envelope record_value =
  let record = record_object "Harmovela envelope" record_value in
  let envelope_id = text_field record "id" "id" in
  ignore (text_field record "source" "source");
  let event_ref = map_ref (String "harmovela") (String "event")
    (Object [("id", String envelope_id)]) false in
  let correlation_fields =
    if has_field "correlation_id" record then
      let correlation_id = text_field record "correlation_id" "correlation_id" in
      [("correlationRef", Object [
        ("source", String "harmovela"); ("type", String "correlation");
        ("id", String correlation_id); ("verified", Bool false)])]
    else [] in
  let links =
    if has_field "causation_id" record then
      let causation_id = text_field record "causation_id" "causation_id" in
      [Object [
        ("type", String "triggered-by");
        ("target", Object [
          ("source", String "harmovela"); ("type", String "event");
          ("id", String causation_id); ("verified", Bool false)])]]
    else [] in
  Object ([("eventRef", event_ref); ("causalLinks", Array links)] @ correlation_fields)

let validate_observed record label =
  (match lookup_field "sourceVerified" record with
   | Some (Bool true) -> ()
   | _ -> raise_invalid (label ^ ": observed state requires sourceVerified"));
  (match lookup_field "sourceClass" record with
   | Some (String "independent-observer") -> ()
   | _ -> raise_invalid (label ^ ": observed state requires independent-observer"));
  let evidence = match lookup_field "evidenceRef" record with
    | Some (Object fields) when fields <> [] -> Object fields
    | _ -> raise_invalid (label ^ ": observed state requires evidenceRef") in
  ignore (validate_ref evidence None false)

let map_ontovela_assertion record_value =
  let record = record_object "ONTOVELA StateAssertion" record_value in
  let assertion_id = text_field record "id" "id" in
  ignore (text_field record "source" "source");
  let state_kind = text_field record "stateKind" "stateKind" in
  if not (List.mem state_kind world_state_kinds) then
    raise_invalid "ONTOVELA stateKind not in frozen enum";
  let basis_value = match lookup_field "basisStatus" record with
    | Some item -> item
    | None -> String "ready" in
  let basis_status = match basis_value with
    | String text when List.mem text world_basis_statuses -> text
    | _ -> raise_invalid "ONTOVELA basisStatus not in frozen enum" in
  if basis_status = "ready" && not (List.mem state_kind real_basis_allowed_kinds) then
    raise_invalid "ONTOVELA ready basis requires observed, reported or derived state";
  if state_kind = "observed" then validate_observed record "ONTOVELA assertion";
  let ref_value = map_ref (String "ontovela") (String "assertion")
    (Object [("id", String assertion_id)]) false in
  let evidence_fields = match lookup_field "evidenceRef" record with
    | None -> []
    | Some raw -> [("evidenceRef", validate_ref raw None true)] in
  Object ([("assertionRef", ref_value); ("stateKind", String state_kind);
           ("basisStatus", String basis_status)] @ evidence_fields)

let map_ontovela_effect record_value =
  let record = record_object "ONTOVELA effect" record_value in
  let effect_id = text_field record "effectId" "effectId" in
  let state_kind = text_field record "stateKind" "stateKind" in
  if not (List.mem state_kind world_state_kinds) then
    raise_invalid "ONTOVELA effect stateKind is required and must be in frozen enum";
  if state_kind = "observed" then validate_observed record "ONTOVELA effect";
  let evidence_raw = match lookup_field "evidenceRef" record with
    | Some (Object _ as value) -> value
    | _ -> raise_invalid "ONTOVELA effect requires evidenceRef" in
  let effect_ref = map_ref (String "ontovela") (String "effect")
    (Object [("id", String effect_id)]) false in
  let assertion_id = match lookup_field "assertionId" record with
    | Some value when json_truthy value ->
        (match value with String text -> text | _ -> raise_invalid "ONTOVELA assertionId must be a string")
    | _ -> "effect:" ^ effect_id in
  let assertion_ref = map_ref (String "ontovela") (String "assertion")
    (Object [("id", String assertion_id)]) false in
  let evidence = validate_ref evidence_raw None true in
  Object [
    ("effectRef", effect_ref);
    ("assertionRef", assertion_ref);
    ("stateKind", String state_kind);
    ("evidenceRef", evidence)
  ]

let map_kelivela_record record_value =
  let record = record_object "Kelivela record" record_value in
  let ref_value = match lookup_field "kind" record with
    | Some (String "sandbox") ->
        let identifier = text_field record "id" "id" in
        map_ref (String "kelivela") (String "sandbox")
          (Object [("id", String identifier)]) false
    | Some (String "operation") ->
        let identifier = text_field record "id" "id" in
        map_ref (String "kelivela") (String "operation")
          (Object [("id", String identifier)]) false
    | _ -> raise_invalid "unknown Kelivela mapping kind" in
  Object [("ref", ref_value)]
