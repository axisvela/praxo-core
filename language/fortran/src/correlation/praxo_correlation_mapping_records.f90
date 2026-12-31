module praxo_correlation_mapping_records
  use iso_fortran_env, only: int64
  use praxo_types, only: sdk_error, same_string
  use praxo_json, only: json_document, json_children, json_kind, json_text
  use praxo_correlation_types
  use praxo_correlation_json
  use praxo_correlation_snapshot_util
  use praxo_correlation_mapping_util
  implicit none
  private
  public :: correlation_map_symbivela_record, correlation_map_rheovela_record
  public :: correlation_map_aegivela_record, correlation_map_harmovela_envelope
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

  integer function pick_truthy(doc, node, key_a, key_b, key_c) result(field)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    character(*), intent(in) :: key_a, key_b, key_c
    character(len=64) :: keys(3)
    integer :: i
    keys(1) = key_a
    keys(2) = key_b
    keys(3) = key_c
    field = 0
    do i = 1, 3
      if (len_trim(keys(i)) == 0) cycle
      field = corr_field(doc, node, trim(keys(i)))
      if (field > 0) then
        if (record_truthy(doc, field)) return
      end if
    end do
    field = 0
  end function

  subroutine identifier_from_field(doc, field, error, output)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: field
    type(sdk_error), intent(inout) :: error
    character(:), allocatable, intent(out) :: output
    output = ''
    if (field == 0) then
      call correlation_fail(error, CORRELATION_INVALID, &
        'id must be a non-empty trimmed string')
      return
    end if
    if (json_kind(doc, field) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'id must be a non-empty trimmed string')
      return
    end if
    call map_text_of_node(doc, field, 'id', error, output)
  end subroutine

  subroutine map_version_optional(doc, error, present, version)
    type(json_document), intent(in) :: doc
    type(sdk_error), intent(inout) :: error
    logical, intent(out) :: present
    character(:), allocatable, intent(out) :: version
    present = corr_field(doc, 1, 'version') > 0
    version = ''
    if (present) call map_text(doc, 1, 'version', error, version)
  end subroutine

  subroutine int_text(value, buffer)
    integer(int64), intent(in) :: value
    character(32), intent(out) :: buffer
    write(buffer, '(i0)') value
  end subroutine

  subroutine correlation_map_symbivela_record(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: kind, source_system, source, identifier, version
    character(:), allocatable :: ref_json, out, value
    integer :: node, field
    logical :: ok, version_present, has_source_system
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'kind')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'unknown SYMBIVELA mapping kind')
      return
    end if
    kind = json_text(doc, node)
    source_system = ''
    has_source_system = .false.
    node = corr_field(doc, 1, 'source_system')
    if (node > 0 .and. json_kind(doc, node) /= 'Z') then
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'unknown SYMBIVELA source_system')
        return
      end if
      source_system = json_text(doc, node)
      if (.not. (same_string(source_system, 'aegivela') .or. &
          same_string(source_system, 'symbivela'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'unknown SYMBIVELA source_system')
        return
      end if
      has_source_system = .true.
    end if
    if (same_string(kind, 'approval')) then
      if (has_source_system) then
        source = source_system
      else
        source = 'symbivela'
      end if
      field = pick_truthy(doc, 1, 'approval_id', 'id', '')
      if (same_string(source, 'aegivela')) then
        node = corr_field(doc, 1, 'source_ref')
        if (node > 0 .and. record_truthy(doc, node)) field = node
      else
        node = corr_field(doc, 1, 'source_ref')
        if (node > 0 .and. json_kind(doc, node) /= 'Z') then
          call map_text(doc, 1, 'source_ref', error, value)
          if (error%failed()) return
          identifier = value
          field = -1
        end if
      end if
      if (field /= -1) call identifier_from_field(doc, field, error, identifier)
      if (error%failed()) return
      call map_version_optional(doc, error, version_present, version)
      if (error%failed()) return
      call map_ref_from_parts(source, 'approval', identifier, version, &
        version_present, .false., .false., result_json, error)
      return
    end if
    if (same_string(kind, 'humanDecision')) then
      field = pick_truthy(doc, 1, 'decision_id', 'id', '')
      call identifier_from_field(doc, field, error, identifier)
      if (error%failed()) return
      call map_version_optional(doc, error, version_present, version)
      if (error%failed()) return
      call map_ref_from_parts('symbivela', 'humanDecision', identifier, version, &
        version_present, .false., .false., ref_json, error)
      if (error%failed()) return
      if (corr_field(doc, 1, 'context_digest') > 0) then
        call map_text(doc, 1, 'context_digest', error, value)
        if (error%failed()) return
        out = '{"ref":'//ref_json//',"contextDigest":'//corr_quote(value)//'}'
        result_json = corr_canonical_text(out, ok)
        if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
          'SYMBIVELA mapping failed')
      else
        result_json = ref_json
      end if
      return
    end if
    call correlation_fail(error, CORRELATION_INVALID, &
      'unknown SYMBIVELA mapping kind')
  end subroutine

  subroutine correlation_map_rheovela_record(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: kind, identifier, out, ref_json, value
    integer :: node, field, lease_node
    integer(int64) :: int_value
    character(len=32) :: buffer
    logical :: ok
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    node = corr_field(doc, 1, 'kind')
    if (node == 0 .or. json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'unknown RHEOVELA mapping kind')
      return
    end if
    kind = json_text(doc, node)
    if (same_string(kind, 'process') .or. same_string(kind, 'workItem') .or. &
        same_string(kind, 'work_item')) then
      field = pick_truthy(doc, 1, 'stream_id', 'work_item_id', 'id')
      call identifier_from_field(doc, field, error, identifier)
      if (error%failed()) return
      call map_ref_from_parts('rheovela', 'process', identifier, '', .false., &
        .false., .false., ref_json, error)
      if (error%failed()) return
      if (corr_field(doc, 1, 'wal_time') > 0) then
        call correlation_fail(error, CORRELATION_INVALID, 'RHEOVELA wall_time typo')
        return
      end if
      node = map_fetch_fallback(doc, 1, 'lamport', 'lamport_clock')
      if (node > 0 .and. json_kind(doc, node) /= 'Z') then
        call corr_json_int(doc, node, int_value, ok)
        if (.not. ok .or. int_value < 0_int64) then
          call correlation_fail(error, CORRELATION_INVALID, &
            'RHEOVELA lamport must be a non-negative integer')
          return
        end if
      end if
      lease_node = corr_field(doc, 1, 'lease')
      if (lease_node > 0 .and. json_kind(doc, lease_node) /= 'Z') then
        if (json_kind(doc, lease_node) /= 'O') then
          call correlation_fail(error, CORRELATION_INVALID, &
            'RHEOVELA lease must be an object')
          return
        end if
        call check_lease_string(doc, lease_node, 'token', error)
        if (error%failed()) return
        call check_lease_string(doc, lease_node, 'fencingToken', error)
        if (error%failed()) return
        call check_lease_string(doc, lease_node, 'fencing_token', error)
        if (error%failed()) return
      end if
      out = '{"ref":'//ref_json//',"orderingAuthority":"rheovela"'
      if (same_string(kind, 'workItem') .or. same_string(kind, 'work_item')) then
        if (corr_field(doc, 1, 'work_item_id') > 0) then
          call map_text(doc, 1, 'work_item_id', error, value)
        else
          call map_text(doc, 1, 'id', error, value)
        end if
        if (error%failed()) return
        out = out//',"workItemId":'//corr_quote(value)
      end if
      out = out//'}'
      result_json = corr_canonical_text(out, ok)
      if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
        'RHEOVELA mapping failed')
      return
    end if
    if (same_string(kind, 'event')) then
      call map_text(doc, 1, 'id', error, identifier)
      if (error%failed()) return
      call map_ref_from_parts('rheovela', 'event', identifier, '', .false., &
        .false., .false., ref_json, error)
      if (error%failed()) return
      out = '{"ref":'//ref_json//',"orderingAuthority":"rheovela"'
      if (corr_field(doc, 1, 'stream_id') > 0) then
        call map_text(doc, 1, 'stream_id', error, value)
        if (error%failed()) return
        out = out//',"streamId":'//corr_quote(value)
      end if
      if (corr_field(doc, 1, 'lamport_clock') > 0 .or. &
          corr_field(doc, 1, 'lamport') > 0) then
        node = map_fetch_fallback(doc, 1, 'lamport_clock', 'lamport')
        call corr_json_int(doc, node, int_value, ok)
        if (.not. ok .or. int_value < 0_int64) then
          call correlation_fail(error, CORRELATION_INVALID, &
            'RHEOVELA lamport_clock must be a non-negative integer')
          return
        end if
        call int_text(int_value, buffer)
        out = out//',"lamportClock":'//trim(buffer)
      end if
      if (corr_field(doc, 1, 'wall_time') > 0) then
        call map_text(doc, 1, 'wall_time', error, value)
        if (error%failed()) return
        out = out//',"wallTime":'//corr_quote(value)
      end if
      out = out//'}'
      result_json = corr_canonical_text(out, ok)
      if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
        'RHEOVELA mapping failed')
      return
    end if
    call correlation_fail(error, CORRELATION_INVALID, 'unknown RHEOVELA mapping kind')
  end subroutine

  subroutine check_lease_string(doc, lease_node, key, error)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: lease_node
    character(*), intent(in) :: key
    type(sdk_error), intent(inout) :: error
    integer :: node
    node = corr_field(doc, lease_node, key)
    if (node == 0) return
    if (json_kind(doc, node) /= 'S') then
      call correlation_fail(error, CORRELATION_INVALID, &
        'RHEOVELA lease '//key//' must be string')
    end if
  end subroutine

  subroutine correlation_map_aegivela_record(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: kind, identifier, value, version, ref_json, out
    integer :: field
    logical :: ok, version_present, has_evaluation
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    call map_text(doc, 1, 'kind', error, kind)
    if (error%failed()) return
    if (.not. (same_string(kind, 'policyEvaluation') .or. &
        same_string(kind, 'policyDecision') .or. same_string(kind, 'approval') .or. &
        same_string(kind, 'grant') .or. same_string(kind, 'evidence'))) then
      call correlation_fail(error, CORRELATION_INVALID, 'unknown AEGIVELA mapping kind')
      return
    end if
    call check_conflict(doc, 'trace_id', 'traceId', error)
    if (error%failed()) return
    call check_conflict(doc, 'evaluation_id', 'evaluationId', error)
    if (error%failed()) return
    if (corr_field(doc, 1, 'trace_id') > 0) then
      call map_text(doc, 1, 'trace_id', error, value)
      if (error%failed()) return
    end if
    if (corr_field(doc, 1, 'traceId') > 0) then
      call map_text(doc, 1, 'traceId', error, value)
      if (error%failed()) return
    end if
    if (same_string(kind, 'policyEvaluation')) then
      field = pick_truthy(doc, 1, 'evaluationId', 'evaluation_id', 'id')
    else
      field = pick_truthy(doc, 1, 'decisionId', 'id', '')
    end if
    call identifier_from_field(doc, field, error, identifier)
    if (error%failed()) return
    call map_version_optional(doc, error, version_present, version)
    if (error%failed()) return
    call map_ref_from_parts('aegivela', kind, identifier, version, version_present, &
      .false., .false., ref_json, error)
    if (error%failed()) return
    out = '{"ref":'//ref_json
    if (same_string(kind, 'policyDecision')) then
      field = pick_truthy(doc, 1, 'policyEvaluationId', 'evaluationId', 'evaluation_id')
      has_evaluation = field > 0
      if (has_evaluation) then
        call identifier_from_field(doc, field, error, identifier)
        if (error%failed()) return
        call map_ref_from_parts('aegivela', 'policyEvaluation', identifier, '', &
          .false., .false., .false., value, error)
        if (error%failed()) return
        out = out//',"evaluationRef":'//value
      end if
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'AEGIVELA mapping failed')
  end subroutine

  subroutine check_conflict(doc, snake, camel, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: snake, camel
    type(sdk_error), intent(inout) :: error
    integer :: a, b
    a = corr_field(doc, 1, snake)
    b = corr_field(doc, 1, camel)
    if (a > 0 .and. b > 0) then
      if (.not. same_string(corr_canonical(doc, a), corr_canonical(doc, b))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'conflicting AEGIVELA '//snake//'/'//camel)
      end if
    end if
  end subroutine

  subroutine correlation_map_harmovela_envelope(record_json, result_json, error)
    character(*), intent(in) :: record_json
    character(:), allocatable, intent(out) :: result_json
    type(sdk_error), intent(out) :: error
    type(json_document) :: doc
    character(:), allocatable :: envelope_id, event_ref, out, value, out_ref
    character(:), allocatable :: links, links2, item_source, item_id
    integer, allocatable :: children(:)
    integer :: node, field, i, delivery_node
    logical :: ok, has_correlation, has_causation
    result_json = ''
    call map_record_object(record_json, doc, error)
    if (error%failed()) return
    call map_text(doc, 1, 'id', error, envelope_id)
    if (error%failed()) return
    call map_text(doc, 1, 'source', error, value)
    if (error%failed()) return
    call map_ref_from_parts('harmovela', 'event', envelope_id, '', .false., &
      .false., .false., event_ref, error)
    if (error%failed()) return
    out = '{"eventRef":'//event_ref
    has_correlation = corr_field(doc, 1, 'correlation_id') > 0
    if (has_correlation) then
      call map_text(doc, 1, 'correlation_id', error, value)
      if (error%failed()) return
      out_ref = '{"source":"harmovela","type":"correlation","id":'// &
        corr_quote(value)//',"verified":false}'
      out = out//',"correlationRef":'//out_ref
    end if
    links = '['
    has_causation = corr_field(doc, 1, 'causation_id') > 0
    if (has_causation) then
      call map_text(doc, 1, 'causation_id', error, value)
      if (error%failed()) return
      links = links//'{"type":"triggered-by","target":{"source":"harmovela",'// &
        '"type":"event","id":'//corr_quote(value)//',"verified":false}}'
    end if
    links = links//']'
    out = out//',"causalLinks":'//links
    call append_harmovela_optional(doc, 'target', out, error)
    if (error%failed()) return
    call append_harmovela_optional(doc, 'topic', out, error)
    if (error%failed()) return
    call append_harmovela_optional(doc, 'session_id', out, error)
    if (error%failed()) return
    call append_harmovela_optional(doc, 'conversation_id', out, error)
    if (error%failed()) return
    call append_harmovela_optional(doc, 'task_id', out, error)
    if (error%failed()) return
    call append_harmovela_optional(doc, 'parent_task_id', out, error)
    if (error%failed()) return
    delivery_node = corr_field(doc, 1, 'delivery')
    if (delivery_node > 0) then
      if (json_kind(doc, delivery_node) /= 'O') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela delivery must be an object')
        return
      end if
      call check_delivery(doc, delivery_node, error)
      if (error%failed()) return
    end if
    if (corr_field(doc, 1, 'source_trust') > 0) then
      node = corr_field(doc, 1, 'source_trust')
      if (json_kind(doc, node) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela source_trust not in frozen enum')
        return
      end if
      value = json_text(doc, node)
      if (.not. (same_string(value, 'verified') .or. &
          same_string(value, 'attested') .or. same_string(value, 'unverified') .or. &
          same_string(value, 'signed'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela source_trust not in frozen enum')
        return
      end if
      out = out//',"sourceTrust":'//corr_quote(value)
    end if
    node = corr_field(doc, 1, 'evidence_chain')
    if (node > 0) then
      if (json_kind(doc, node) /= 'A') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela evidence_chain must be array')
        return
      end if
      children = json_children(doc, node)
      links2 = '['
      do i = 1, size(children)
        if (json_kind(doc, children(i)) /= 'O') then
          call correlation_fail(error, CORRELATION_INVALID, &
            'Harmovela evidence_chain item must be an object')
          return
        end if
        call map_text(doc, children(i), 'source', error, item_source)
        if (error%failed()) return
        call map_text(doc, children(i), 'id', error, item_id)
        if (error%failed()) return
        if (i > 1) links2 = links2//','
        links2 = links2//'{"source":'//corr_quote(item_source)//',"id":'// &
          corr_quote(item_id)//'}'
      end do
      links2 = links2//']'
      out = out//',"evidenceChain":'//links2
    end if
    out = out//'}'
    result_json = corr_canonical_text(out, ok)
    if (.not. ok) call correlation_fail(error, CORRELATION_INVALID, &
      'Harmovela mapping failed')
    if (.false.) then
      field = 0
    end if
  end subroutine

  subroutine append_harmovela_optional(doc, key, out, error)
    type(json_document), intent(in) :: doc
    character(*), intent(in) :: key
    character(:), allocatable, intent(inout) :: out
    type(sdk_error), intent(inout) :: error
    character(:), allocatable :: value
    if (corr_field(doc, 1, key) == 0) return
    call map_text(doc, 1, key, error, value)
    if (error%failed()) return
    out = out//','//corr_quote(key)//':'//corr_quote(value)
  end subroutine

  subroutine check_delivery(doc, node, error)
    type(json_document), intent(in) :: doc
    integer, intent(in) :: node
    type(sdk_error), intent(inout) :: error
    integer :: child, seq_node
    character(:), allocatable :: value
    integer(int64) :: seq_value
    logical :: ok, bool_value
    child = corr_field(doc, node, 'mode')
    if (child > 0) then
      if (json_kind(doc, child) /= 'S') then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela delivery.mode not in frozen enum')
        return
      end if
      value = json_text(doc, child)
      if (.not. (same_string(value, 'best_effort') .or. &
          same_string(value, 'at_least_once') .or. &
          same_string(value, 'replayable'))) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela delivery.mode not in frozen enum')
        return
      end if
    end if
    seq_node = corr_field(doc, node, 'sequence')
    if (seq_node > 0) then
      call corr_json_int(doc, seq_node, seq_value, ok)
      if (.not. ok .or. seq_value < 0_int64) then
        call correlation_fail(error, CORRELATION_INVALID, &
          'Harmovela delivery.sequence must be non-negative integer')
        return
      end if
    end if
    if (corr_field(doc, node, 'cursor') > 0) then
      call map_text(doc, node, 'cursor', error, value)
      if (error%failed()) return
    end if
    if (corr_field(doc, node, 'ack') > 0) then
      call map_bool(doc, node, 'ack', error, bool_value)
      if (error%failed()) return
    end if
  end subroutine
end module praxo_correlation_mapping_records
