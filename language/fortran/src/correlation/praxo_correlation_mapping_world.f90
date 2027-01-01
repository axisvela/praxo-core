module praxo_correlation_mapping_world
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_profile, only: correlation_validate_ref
  use praxo_correlation_mapping_util
  implicit none
  private
  public :: correlation_map_ontovela_assertion, correlation_map_ontovela_effect
  public :: correlation_map_kelivela_record
contains
  logical function record_truthy(doc, node) result(truthy)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character :: kind
    character(:), allocatable :: text
    truthy = .false.
    if (node < 1 .or. node > size(doc%nodes)) return
    kind = json_kind(doc, node)
    if (kind == 'Z' .or. kind == 'F') return
    if (kind == 'T') then
      truthy = .true.
      return
    end if
    if (kind == 'S') then
      truthy = len(json_text(doc, node)) > 0
      return
    end if
    if (kind == 'A' .or. kind == 'O') then
      truthy = size(json_children(doc, node)) > 0
      return
    end if
    if (kind == 'N') then
      text = json_text(doc, node)
      truthy = .not. (text == '0' .or. text == '0.0' .or. text == '-0' .or. &
        text == '-0.0')
    end if
  end function

  subroutine map_observed(doc, node, label, error)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: label
    type(sdk_error), intent(inout) :: error
    integer :: field, source_class_node, evidence_node
    character(:), allocatable :: value, validated
    logical :: ok
    field = map_fetch_fallback(doc, node, 'sourceVerified', 'source_verified')
    if (field == 0 .or. json_kind(doc, field) /= 'T') then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//': observed state requires sourceVerified')
      return
    end if
    source_class_node = map_fetch_fallback(doc, node, 'sourceClass', 'source_class')
    if (source_class_node == 0 .or. json_kind(doc, source_class_node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//': observed state requires independent-observer')
      return
    end if
    value = json_text(doc, source_class_node)
    if (.not. same_string(value, 'independent-observer')) then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//': observed state requires independent-observer')
      return
    end if
    evidence_node = map_fetch_fallback(doc, node, 'evidenceRef', 'evidence_ref')
    if (evidence_node == 0 .or. json_kind(doc, evidence_node) /= 'O' .or. &
        size(json_children(doc, evidence_node)) == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        label//': observed state requires evidenceRef')
      return
    end if
    call correlation_validate_ref(corr_child_text(doc, evidence_node), .false., &
      validated, error)
    if (error%failed()) return
    if (.false.) ok = .false.
  end subroutine

  subroutine correlation_map_ontovela_assertion(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: assertion_id, state_kind, basis_status, out
    character(:), allocatable :: value, ref_json, evidence_json
    integer :: node, field, kind_field, basis_field
    logical :: ok, found, found_basis, basis_default, state_ok
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'id')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ONTOVELA id required')
      return
    end if
    call map_text(doc, 1, 'id', error, assertion_id)
    if (error%failed()) return
    call map_text(doc, 1, 'source', error, value)
    if (error%failed()) return
    call map_snake_camel(doc, 1, 'state_kind', 'stateKind', error, found, value, kind_field)
    if (error%failed()) return
    if (.not. found .or. json_kind(doc, kind_field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ONTOVELA stateKind required')
      return
    end if
    call map_text_of_node(doc, kind_field, value, error, state_kind)
    if (error%failed()) return
    if (.not. (same_string(state_kind, 'observed') .or. &
        same_string(state_kind, 'reported') .or. same_string(state_kind, 'derived') .or. &
        same_string(state_kind, 'inferred') .or. same_string(state_kind, 'predicted') .or. &
        same_string(state_kind, 'simulated'))) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA stateKind not in frozen enum')
      return
    end if
    call map_snake_camel(doc, 1, 'basis_status', 'basisStatus', error, found_basis, &
      value, basis_field)
    if (error%failed()) return
    basis_default = .not. found_basis .or. json_kind(doc, basis_field) == 'Z'
    if (basis_default) then
      basis_status = 'ready'
    else
      if (json_kind(doc, basis_field) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'ONTOVELA basisStatus not in frozen enum')
        return
      end if
      call map_text_of_node(doc, basis_field, value, error, basis_status)
      if (error%failed()) return
      if (.not. (same_string(basis_status, 'ready') .or. &
          same_string(basis_status, 'stale') .or. same_string(basis_status, 'unknown') .or. &
          same_string(basis_status, 'conflicted'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'ONTOVELA basisStatus not in frozen enum')
        return
      end if
    end if
    state_ok = same_string(state_kind, 'observed') .or. &
      same_string(state_kind, 'reported') .or. same_string(state_kind, 'derived')
    if (same_string(basis_status, 'ready') .and. .not. state_ok) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA ready basis requires observed, reported or derived state')
      return
    end if
    if (same_string(state_kind, 'observed')) then
      call map_observed(doc, 1, 'ONTOVELA assertion', error)
      if (error%failed()) return
    end if
    call map_ref_from_parts('ontovela', 'assertion', assertion_id, '', .false., &
      .false., .false., ref_json, error)
    if (error%failed()) return
    out = '{"assertionRef":'//ref_json//',"stateKind":'//corr_quote(state_kind)// &
      ',"basisStatus":'//corr_quote(basis_status)
    call map_snake_camel(doc, 1, 'evidence_ref', 'evidenceRef', error, found, value, field)
    if (error%failed()) return
    if (found .and. json_kind(doc, field) /= 'Z') then
      call correlation_validate_ref(corr_child_text(doc, field), .true., evidence_json, error)
      if (error%failed()) return
      out = out//',"evidenceRef":'//evidence_json
    end if
    call append_time_pair(doc, 'event_time', 'eventTime', 'eventTime', out, error)
    if (error%failed()) return
    call append_time_pair(doc, 'system_time', 'systemTime', 'systemTime', out, error)
    if (error%failed()) return
    call append_time_pair(doc, 'as_of', 'asOf', 'asOf', out, error)
    if (error%failed()) return
    call append_time_pair(doc, 'as_known', 'asKnown', 'asKnown', out, error)
    if (error%failed()) return
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'ONTOVELA assertion serialization failed')
  end subroutine

  subroutine append_time_pair(doc, snake, camel, out_key, out, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: snake, camel, out_key
    character(:), allocatable, intent(inout) :: out
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: key, value
    integer :: field
    logical :: found
    call map_snake_camel(doc, 1, snake, camel, error, found, key, field)
    if (error%failed()) return
    if (.not. found .or. json_kind(doc, field) == 'Z') return
    if (json_kind(doc, field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA '//out_key//' must be string')
      return
    end if
    value = json_text(doc, field)
    out = out//','//corr_quote(out_key)//':'//corr_quote(value)
  end subroutine

  subroutine correlation_map_ontovela_effect(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: effect_id, state_kind, out, evidence_key
    character(:), allocatable :: effect_ref, assertion_ref, assertion_id, evidence_json
    character(:), allocatable :: key
    integer :: node, kind_field, evidence_field, assertion_field, evidence_key_field
    logical :: ok, found, has_assertion
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    node = map_fetch_fallback(doc, 1, 'effectId', 'effect_id')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'ONTOVELA effectId must be string')
      return
    end if
    if (corr_field(doc, 1, 'effectId') > 0) then
      call map_text(doc, 1, 'effectId', error, effect_id)
    else
      call map_text(doc, 1, 'effect_id', error, effect_id)
    end if
    if (error%failed()) return
    call map_snake_camel(doc, 1, 'state_kind', 'stateKind', error, found, key, kind_field)
    if (error%failed()) return
    if (.not. found .or. json_kind(doc, kind_field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA effect stateKind is required and must be in frozen enum')
      return
    end if
    call map_text_of_node(doc, kind_field, key, error, state_kind)
    if (error%failed()) return
    if (.not. (same_string(state_kind, 'observed') .or. &
        same_string(state_kind, 'reported') .or. same_string(state_kind, 'derived') .or. &
        same_string(state_kind, 'inferred') .or. same_string(state_kind, 'predicted') .or. &
        same_string(state_kind, 'simulated'))) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA effect stateKind is required and must be in frozen enum')
      return
    end if
    if (same_string(state_kind, 'observed')) then
      call map_observed(doc, 1, 'ONTOVELA effect', error)
      if (error%failed()) return
    end if
    call map_snake_camel(doc, 1, 'evidence_ref', 'evidenceRef', error, found, &
      evidence_key, evidence_field)
    if (error%failed()) return
    if (.not. found .or. json_kind(doc, evidence_field) /= 'O') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA effect requires evidenceRef')
      return
    end if
    call map_ref_from_parts('ontovela', 'effect', effect_id, '', .false., &
      .false., .false., effect_ref, error)
    if (error%failed()) return
    assertion_id = 'effect:'//effect_id
    has_assertion = .false.
    assertion_field = corr_field(doc, 1, 'assertionId')
    if (assertion_field > 0 .and. record_truthy(doc, assertion_field)) then
      has_assertion = .true.
    else
      assertion_field = corr_field(doc, 1, 'assertion_id')
      if (assertion_field > 0 .and. record_truthy(doc, assertion_field)) then
        has_assertion = .true.
      end if
    end if
    if (has_assertion) then
      if (json_kind(doc, assertion_field) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'ONTOVELA assertionId must be a string')
        return
      end if
      assertion_id = json_text(doc, assertion_field)
    end if
    call map_ref_from_parts('ontovela', 'assertion', assertion_id, '', .false., &
      .false., .false., assertion_ref, error)
    if (error%failed()) return
    evidence_key_field = corr_field(doc, 1, evidence_key)
    call correlation_validate_ref(corr_child_text(doc, evidence_key_field), .true., &
      evidence_json, error)
    if (error%failed()) return
    out = '{"effectRef":'//effect_ref//',"assertionRef":'//assertion_ref// &
      ',"stateKind":'//corr_quote(state_kind)//',"evidenceRef":'//evidence_json
    call append_effect_time(doc, 'event_time', 'eventTime', 'eventTime', out, error)
    if (error%failed()) return
    call append_effect_time(doc, 'system_time', 'systemTime', 'systemTime', out, error)
    if (error%failed()) return
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'ONTOVELA effect serialization failed')
  end subroutine

  subroutine append_effect_time(doc, snake, camel, out_key, out, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: snake, camel, out_key
    character(:), allocatable, intent(inout) :: out
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: key, value
    integer :: field
    logical :: found
    call map_snake_camel(doc, 1, snake, camel, error, found, key, field)
    if (error%failed()) return
    if (.not. found .or. json_kind(doc, field) == 'Z') return
    if (json_kind(doc, field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'ONTOVELA '//out_key//' must be string')
      return
    end if
    value = json_text(doc, field)
    out = out//','//corr_quote(out_key)//':'//corr_quote(value)
  end subroutine

  subroutine correlation_map_kelivela_record(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: kind, identifier, ref_json, out, state, stop_value
    character(:), allocatable :: effect_certainty
    integer :: node, state_node, stop_node, effect_node, exit_node
    integer(int64) :: exit_value
    logical :: ok, state_present, stop_present, effect_present, exit_ok
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'kind')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown Kelivela mapping kind')
      return
    end if
    kind = json_text(doc, node)
    if (.not. (same_string(kind, 'sandbox') .or. same_string(kind, 'operation'))) then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown Kelivela mapping kind')
      return
    end if
    call map_text(doc, 1, 'id', error, identifier)
    if (error%failed()) return
    call map_ref_from_parts('kelivela', kind, identifier, '', .false., .false., &
      .false., ref_json, error)
    if (error%failed()) return
    out = '{"ref":'//ref_json
    if (.not. same_string(kind, 'operation')) then
      out = out//'}'
      result_json = corr_canonical_text(out, ok)
      if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
        'Kelivela mapping failed')
      return
    end if
    state = ''
    state_present = .false.
    state_node = corr_field(doc, 1, 'state')
    if (state_node > 0 .and. json_kind(doc, state_node) /= 'Z') then
      if (json_kind(doc, state_node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela operation state not in frozen enum')
        return
      end if
      state = json_text(doc, state_node)
      if (.not. (same_string(state, 'queued') .or. &
          same_string(state, 'running') .or. same_string(state, 'cancel_requested') .or. &
          same_string(state, 'outcome_unknown') .or. &
          same_string(state, 'succeeded') .or. same_string(state, 'failed') .or. &
          same_string(state, 'canceled'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela operation state not in frozen enum')
        return
      end if
      state_present = .true.
      out = out//',"state":'//corr_quote(state)
    end if
    stop_value = ''
    stop_present = .false.
    stop_node = map_fetch_fallback(doc, 1, 'stopEvidence', 'stop_evidence')
    if (stop_node > 0 .and. json_kind(doc, stop_node) /= 'Z') then
      if (json_kind(doc, stop_node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela stopEvidence must be non-empty string')
        return
      end if
      stop_value = json_text(doc, stop_node)
      if (len(stop_value) == 0) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela stopEvidence must be non-empty string')
        return
      end if
      stop_present = .true.
      out = out//',"stopEvidence":'//corr_quote(stop_value)
    end if
    effect_certainty = ''
    effect_present = .false.
    effect_node = map_fetch_fallback(doc, 1, 'effectCertainty', 'effect_certainty')
    if (effect_node > 0 .and. json_kind(doc, effect_node) /= 'Z') then
      if (json_kind(doc, effect_node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela effectCertainty not in frozen enum')
        return
      end if
      effect_certainty = json_text(doc, effect_node)
      if (.not. (same_string(effect_certainty, 'not-started') .or. &
          same_string(effect_certainty, 'proven-no-effect') .or. &
          same_string(effect_certainty, 'committed') .or. &
          same_string(effect_certainty, 'unknown'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Kelivela effectCertainty not in frozen enum')
        return
      end if
      effect_present = .true.
      out = out//',"effectCertainty":'//corr_quote(effect_certainty)
    end if
    if (state_present .or. stop_present .or. effect_present) then
      if (.not. effect_present) then
        effect_certainty = 'unknown'
        if (state_present .and. same_string(state, 'queued')) then
          effect_certainty = 'not-started'
        else if (state_present .and. same_string(state, 'canceled') .and. &
            stop_present .and. same_string(stop_value, 'not_started')) then
          effect_certainty = 'not-started'
        else if (state_present .and. same_string(state, 'outcome_unknown')) then
          effect_certainty = 'unknown'
        else if (state_present .and. same_string(state, 'succeeded')) then
          exit_node = map_fetch_fallback(doc, 1, 'exitCode', 'exit_code')
          exit_ok = .false.
          exit_value = 0_int64
          if (exit_node > 0) then
            call corr_json_int(doc, exit_node, exit_value, exit_ok)
          end if
          if (exit_ok .and. exit_value == 0_int64) then
            effect_certainty = 'committed'
          end if
        end if
        out = out//',"effectCertainty":'//corr_quote(effect_certainty)
      end if
      if (state_present .and. same_string(state, 'outcome_unknown')) then
        if (.not. same_string(effect_certainty, 'unknown')) then
          call correlation_fail(error, CORRELATION_INVALID, &
            'Kelivela outcome_unknown requires unknown effect certainty')
          return
        end if
        out = out//',"outcomeUnknown":true'
      end if
      if (same_string(effect_certainty, 'unknown')) then
        out = out//',"retryAuthorized":false'
      end if
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'Kelivela mapping failed')
  end subroutine
end module praxo_correlation_mapping_world
